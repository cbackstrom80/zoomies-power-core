import { Router } from "express";
import { z } from "zod";
import { pool, withTransaction } from "../db.js";
import { requireAccount } from "../lib/auth.js";
import { verifySignedNotification, verifySignedTransaction } from "../lib/apple.js";

export const entitlementsRouter = Router();

entitlementsRouter.get("/v1/entitlements", requireAccount, async (req, res) => {
  const { rows } = await pool.query(
    "SELECT sound_pack_id, apple_product_id, status, source, granted_at FROM entitlements WHERE account_id = $1 AND status = 'active'",
    [req.accountId]
  );
  res.status(200).json({ entitlements: rows });
});

const confirmSchema = z.object({
  jwsRepresentation: z.string().min(1),
  soundPackId: z.string().min(1),
});

// Fast path (§3): called immediately after StoreManager's on-device
// checkVerified(result) succeeds. Independently re-verifies the
// transaction's JWS against Apple's signature chain -- never trusts the
// client's claim that a purchase happened, only Apple's signature.
entitlementsRouter.post("/v1/entitlements/confirm", requireAccount, async (req, res) => {
  const parsed = confirmSchema.safeParse(req.body);
  if (!parsed.success) {
    res.status(400).json({ error: "invalid request", details: parsed.error.flatten() });
    return;
  }

  let transaction;
  try {
    transaction = await verifySignedTransaction(parsed.data.jwsRepresentation);
  } catch (err) {
    res.status(401).json({ error: "invalid transaction signature", details: (err as Error).message });
    return;
  }

  if (transaction.revocationDate) {
    res.status(409).json({ error: "transaction already revoked" });
    return;
  }

  await pool.query(
    `INSERT INTO entitlements (account_id, sound_pack_id, apple_original_transaction_id, apple_product_id, status, source)
     VALUES ($1, $2, $3, $4, 'active', 'iap')
     ON CONFLICT (account_id, sound_pack_id)
     DO UPDATE SET status = 'active', apple_original_transaction_id = EXCLUDED.apple_original_transaction_id,
                    apple_product_id = EXCLUDED.apple_product_id, revoked_at = NULL`,
    [req.accountId, parsed.data.soundPackId, transaction.originalTransactionId, transaction.productId]
  );

  res.status(200).json({ status: "active" });
});

const notificationSchema = z.object({
  signedPayload: z.string().min(1),
});

// Durable path (§3): App Store Server Notifications V2. Source of truth
// for anything that doesn't originate from foreground app activity --
// refunds, revocations, family-sharing changes -- since those can happen
// while the app isn't running. notification_uuid's UNIQUE constraint
// (0001_init.sql) makes this safe to run twice, which matters because
// Apple retries webhook delivery.
entitlementsRouter.post("/v1/webhooks/appstore", async (req, res) => {
  const parsed = notificationSchema.safeParse(req.body);
  if (!parsed.success) {
    res.status(400).json({ error: "invalid request" });
    return;
  }

  let decoded;
  try {
    decoded = await verifySignedNotification(parsed.data.signedPayload);
  } catch (err) {
    res.status(401).json({ error: "invalid notification signature", details: (err as Error).message });
    return;
  }

  const notificationUUID = decoded.notificationUUID;
  if (!notificationUUID) {
    res.status(400).json({ error: "missing notificationUUID" });
    return;
  }

  await withTransaction(async (client) => {
    const inserted = await client.query(
      `INSERT INTO appstore_notifications (notification_uuid, notification_type, subtype, payload)
       VALUES ($1, $2, $3, $4)
       ON CONFLICT (notification_uuid) DO NOTHING
       RETURNING id`,
      [notificationUUID, decoded.notificationType, decoded.subtype ?? null, JSON.stringify(decoded)]
    );

    // Already processed this exact delivery -- Apple retried, nothing new to do.
    if (inserted.rows.length === 0) return;

    const transactionInfo = decoded.data?.signedTransactionInfo
      ? await verifySignedTransaction(decoded.data.signedTransactionInfo)
      : undefined;

    if (transactionInfo?.originalTransactionId) {
      const isRevoked =
        decoded.notificationType === "REFUND" ||
        decoded.notificationType === "REVOKE" ||
        Boolean(transactionInfo.revocationDate);

      await client.query(
        `UPDATE entitlements
         SET status = $2, revoked_at = CASE WHEN $2 = 'revoked' THEN now() ELSE revoked_at END
         WHERE apple_original_transaction_id = $1`,
        [transactionInfo.originalTransactionId, isRevoked ? "revoked" : "active"]
      );
    }

    await client.query("UPDATE appstore_notifications SET processed_at = now() WHERE notification_uuid = $1", [
      notificationUUID,
    ]);
  });

  // Apple only cares about a 2xx to consider delivery successful.
  res.status(200).json({ received: true });
});
