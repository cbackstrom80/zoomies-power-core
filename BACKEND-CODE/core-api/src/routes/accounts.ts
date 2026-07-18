import { Router } from "express";
import { z } from "zod";
import { pool } from "../db.js";
import { issueSessionToken, requireAccount, verifyAppleIdentityToken } from "../lib/auth.js";

export const accountsRouter = Router();

const signInSchema = z.object({
  identityToken: z.string().min(1),
});

// Exchanges a Sign in with Apple identity token (short-lived, meant for a
// one-time exchange) for a core-api session token (long-lived, what the
// app actually sends on every subsequent request). Upserts the account by
// Apple's stable `sub` -- idempotent, safe to call again on every app launch.
accountsRouter.post("/v1/auth/apple", async (req, res) => {
  const parsed = signInSchema.safeParse(req.body);
  if (!parsed.success) {
    res.status(400).json({ error: "invalid request", details: parsed.error.flatten() });
    return;
  }

  let identity;
  try {
    identity = await verifyAppleIdentityToken(parsed.data.identityToken);
  } catch (err) {
    res.status(401).json({ error: "invalid identity token", details: (err as Error).message });
    return;
  }

  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO accounts (apple_sub, email)
     VALUES ($1, $2)
     ON CONFLICT (apple_sub) DO UPDATE SET email = COALESCE(EXCLUDED.email, accounts.email)
     RETURNING id`,
    [identity.sub, identity.email ?? null]
  );
  const accountId = rows[0].id;

  res.status(200).json({ sessionToken: issueSessionToken(accountId), accountId });
});

accountsRouter.get("/v1/me", requireAccount, async (req, res) => {
  const { rows } = await pool.query<{ id: string; email: string | null; created_at: string }>(
    "SELECT id, email, created_at FROM accounts WHERE id = $1",
    [req.accountId]
  );
  if (rows.length === 0) {
    res.status(404).json({ error: "not found" });
    return;
  }
  res.status(200).json(rows[0]);
});
