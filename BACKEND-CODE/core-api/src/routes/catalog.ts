import { Router } from "express";
import { pool } from "../db.js";
import { requireAccount } from "../lib/auth.js";
import { presignDownloadUrl } from "../lib/storage.js";

export const catalogRouter = Router();

interface SoundPackRow {
  id: string;
  name: string;
  apple_product_id: string | null;
  preview_asset_key: string | null;
  master_asset_key: string | null;
  price_display: string | null;
  is_built_in: boolean;
  compatible_slots: string[];
  pack_type: "sample" | "voice";
  voice_index: number | null;
  description: string | null;
}

// Replaces SoundPack.swift's hardcoded builtins array (for paid packs) and
// StoreManager's hardcoded productIDs array -- this becomes the single
// source of truth for "what sound packs exist" on both sides. Master asset
// URLs are only presigned (and only worth fetching) for packs the caller
// actually owns -- built-ins ship with the app, so they never need one.
catalogRouter.get("/v1/catalog/sound-packs", requireAccount, async (req, res) => {
  const { rows: packs } = await pool.query<SoundPackRow>(
    "SELECT id, name, apple_product_id, preview_asset_key, master_asset_key, price_display, is_built_in, compatible_slots, pack_type, voice_index, description FROM catalog_sound_packs ORDER BY is_built_in DESC, name ASC"
  );

  const { rows: owned } = await pool.query<{ sound_pack_id: string }>(
    "SELECT sound_pack_id FROM entitlements WHERE account_id = $1 AND status = 'active'",
    [req.accountId]
  );
  const ownedIds = new Set(owned.map((r) => r.sound_pack_id));

  const result = await Promise.all(
    packs.map(async (pack) => {
      const owns = pack.is_built_in || ownedIds.has(pack.id);
      return {
        id: pack.id,
        name: pack.name,
        appleProductId: pack.apple_product_id,
        previewAssetUrl: pack.preview_asset_key ? await presignDownloadUrl(pack.preview_asset_key) : null,
        masterAssetUrl: owns && pack.master_asset_key ? await presignDownloadUrl(pack.master_asset_key) : null,
        priceDisplay: pack.price_display,
        isBuiltIn: pack.is_built_in,
        compatibleSlots: pack.compatible_slots,
        owned: owns,
        packType: pack.pack_type,
        voiceIndex: pack.voice_index,
        description: pack.description,
      };
    })
  );

  res.status(200).json({ soundPacks: result });
});
