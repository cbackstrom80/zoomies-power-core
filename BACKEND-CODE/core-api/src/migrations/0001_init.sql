-- Phase 0-1: accounts, devices, catalog, entitlements, and idempotent
-- App Store Server Notification intake. See PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md §2.1, §3.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Parent account identity, keyed on Sign in with Apple's stable "sub" claim.
-- No password/email-verification flow to build -- Apple owns that.
CREATE TABLE accounts (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    apple_sub   TEXT NOT NULL UNIQUE,
    email       TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Server-side mirror of the app's KnownDevice, populated by an opt-in sync
-- from KnownDeviceStore. serial_id stores the nRF52840's factory-unique
-- 64-bit FICR DEVICEID as the *same bit pattern* in a signed BIGINT
-- (two's-complement) -- it's only ever compared for exact equality, never
-- used arithmetically, so the signed/unsigned distinction doesn't matter.
CREATE TABLE devices (
    id                        UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    serial_id                 BIGINT NOT NULL UNIQUE,
    account_id                UUID REFERENCES accounts(id) ON DELETE SET NULL,
    model_type                SMALLINT NOT NULL,
    last_known_firmware_major SMALLINT NOT NULL,
    last_known_firmware_minor SMALLINT NOT NULL,
    last_connected_at         TIMESTAMPTZ,
    created_at                TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX devices_account_id_idx ON devices(account_id);

-- Sound-pack catalog. Built-in packs (ship with the app, e.g. "builtin.bump")
-- have apple_product_id NULL and master_asset_key NULL -- there's nothing to
-- purchase or download, the app already bundles them. Paid packs have both.
CREATE TABLE catalog_sound_packs (
    id                 TEXT PRIMARY KEY,
    name               TEXT NOT NULL,
    apple_product_id   TEXT UNIQUE,
    preview_asset_key  TEXT,
    master_asset_key   TEXT,
    price_display      TEXT,
    is_built_in        BOOLEAN NOT NULL DEFAULT false,
    -- PowerCoreBLE.SoundSlot raw values this pack may be installed to,
    -- e.g. ["bump"] or ["custom1","custom2","custom3"].
    compatible_slots   JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Sound-pack ownership. Reconciled from Apple via two independent paths
-- (on-device JWS confirm, App Store Server Notifications V2) that both
-- ultimately trust Apple's signature, never the client's claim -- see
-- src/lib/apple.ts and src/routes/entitlements.ts.
CREATE TABLE entitlements (
    id                            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id                    UUID NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    sound_pack_id                 TEXT NOT NULL REFERENCES catalog_sound_packs(id),
    apple_original_transaction_id TEXT,
    apple_product_id              TEXT,
    status                        TEXT NOT NULL CHECK (status IN ('active', 'revoked', 'refunded')),
    -- 'promo' covers comped entitlements, e.g. from a support-agent-approved
    -- refund/goodwill action -- same table, no separate code path needed.
    source                        TEXT NOT NULL CHECK (source IN ('iap', 'promo')),
    granted_at                    TIMESTAMPTZ NOT NULL DEFAULT now(),
    revoked_at                    TIMESTAMPTZ,
    UNIQUE (account_id, sound_pack_id)
);

CREATE INDEX entitlements_account_id_idx ON entitlements(account_id);
-- Non-unique: a promo entitlement has no Apple transaction id at all (NULL),
-- and Postgres treats NULLs as distinct for UNIQUE, so a real UNIQUE
-- constraint here wouldn't reliably prevent double-processing an IAP
-- transaction anyway -- idempotency instead comes from
-- appstore_notifications.notification_uuid (below) for the webhook path,
-- and from the (account_id, sound_pack_id) UNIQUE above for the confirm path.
CREATE INDEX entitlements_apple_transaction_idx ON entitlements(apple_original_transaction_id);

-- Idempotent intake for App Store Server Notifications V2. Apple retries
-- webhook delivery, so notification_uuid's UNIQUE constraint is what makes
-- re-processing the same delivery safe to run twice.
CREATE TABLE appstore_notifications (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_uuid  TEXT NOT NULL UNIQUE,
    notification_type  TEXT NOT NULL,
    subtype            TEXT,
    payload            JSONB NOT NULL,
    received_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    processed_at       TIMESTAMPTZ
);
