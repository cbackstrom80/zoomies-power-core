// core-worker: same image as core-api, different entrypoint. This is the
// nightly reconciliation job (run as a K8s CronJob, see
// infra/helm/powercore/templates/core-worker/cronjob-reconcile.yaml) --
// belt-and-suspenders re-pull of entitlement state from Apple's App Store
// Server API directly, in case a webhook was ever missed. Runs once and
// exits; not a long-running process.
import "dotenv/config";
import { appStoreServerApiClient, verifySignedTransaction } from "./lib/apple.js";
import { pool } from "./db.js";

interface EntitlementRow {
  id: string;
  apple_original_transaction_id: string;
}

async function reconcileOne(row: EntitlementRow): Promise<void> {
  const client = appStoreServerApiClient();
  const response = await client.getTransactionInfo(row.apple_original_transaction_id);
  if (!response.signedTransactionInfo) {
    throw new Error(`Apple returned no signedTransactionInfo for ${row.apple_original_transaction_id}`);
  }
  const transaction = await verifySignedTransaction(response.signedTransactionInfo);

  const shouldBeRevoked = Boolean(transaction.revocationDate);
  await pool.query(
    `UPDATE entitlements
     SET status = $2, revoked_at = CASE WHEN $2 = 'revoked' THEN COALESCE(revoked_at, now()) ELSE NULL END
     WHERE id = $1 AND status IS DISTINCT FROM $2`,
    [row.id, shouldBeRevoked ? "revoked" : "active"]
  );
}

async function run() {
  // Only IAP-sourced entitlements have an Apple transaction to check --
  // 'promo' entitlements have no Apple-side state to reconcile against.
  const { rows } = await pool.query<EntitlementRow>(
    "SELECT id, apple_original_transaction_id FROM entitlements WHERE source = 'iap' AND apple_original_transaction_id IS NOT NULL"
  );

  console.log(`reconciling ${rows.length} entitlement(s) against Apple's App Store Server API`);

  let failures = 0;
  for (const row of rows) {
    try {
      await reconcileOne(row);
    } catch (err) {
      failures += 1;
      console.error(`failed to reconcile entitlement ${row.id}:`, (err as Error).message);
    }
  }

  console.log(`done -- ${rows.length - failures} succeeded, ${failures} failed`);
  await pool.end();
  // Non-zero exit on any failure so the CronJob shows as failed and is
  // visible, rather than silently swallowing per-row errors.
  process.exit(failures > 0 ? 1 : 0);
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
