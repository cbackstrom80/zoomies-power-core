import { Router } from "express";
import { pool } from "../db.js";
import { presignDownloadUrl } from "../lib/storage.js";

export const toysRouter = Router();

interface ToyRow {
  id: string;
  name: string;
  description: string;
  price_cents: number;
  currency: string;
  image_key: string | null;
}

// Public on purpose -- browsing the toy catalog shouldn't require signing
// in (unlike /v1/catalog/sound-packs, which needs an account to compute
// ownership). Checkout is where auth becomes optional-not-required; see
// orders.ts.
toysRouter.get("/v1/catalog/toys", async (_req, res) => {
  const { rows } = await pool.query<ToyRow>(
    "SELECT id, name, description, price_cents, currency, image_key FROM catalog_toys WHERE is_active = true ORDER BY name ASC"
  );

  const toys = await Promise.all(
    rows.map(async (toy) => ({
      id: toy.id,
      name: toy.name,
      description: toy.description,
      priceCents: toy.price_cents,
      currency: toy.currency,
      imageUrl: toy.image_key ? await presignDownloadUrl(toy.image_key) : null,
    }))
  );

  res.status(200).json({ toys });
});
