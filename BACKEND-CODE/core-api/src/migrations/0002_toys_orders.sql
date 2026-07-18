-- Physical-toy commerce (PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md Phase 2).
-- Payment provider: Stripe Checkout (hosted page) -- see src/lib/stripe.ts.
--
-- Orders support guest checkout on purpose: buying a physical toy
-- shouldn't require creating a Power Core account first. account_id is
-- nullable and only ever set when the buyer happened to have a valid
-- session at checkout time (e.g. a future "buy from the app" flow) --
-- email (always captured from Stripe) is the durable contact record
-- either way.

CREATE TABLE catalog_toys (
    id             TEXT PRIMARY KEY,
    name           TEXT NOT NULL,
    description    TEXT NOT NULL,
    price_cents    INTEGER NOT NULL CHECK (price_cents > 0),
    currency       TEXT NOT NULL DEFAULT 'usd',
    image_key      TEXT,
    is_active      BOOLEAN NOT NULL DEFAULT true,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE orders (
    id                          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id                  UUID REFERENCES accounts(id) ON DELETE SET NULL,
    email                       TEXT NOT NULL,
    status                      TEXT NOT NULL CHECK (status IN ('pending', 'paid', 'fulfilled', 'cancelled', 'refunded')),
    stripe_checkout_session_id  TEXT NOT NULL UNIQUE,
    stripe_payment_intent_id    TEXT,
    total_cents                 INTEGER NOT NULL,
    currency                    TEXT NOT NULL DEFAULT 'usd',
    shipping_address            JSONB,
    created_at                  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at                  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX orders_account_id_idx ON orders(account_id);
CREATE INDEX orders_email_idx ON orders(email);

CREATE TABLE order_items (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id         UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    toy_id           TEXT NOT NULL REFERENCES catalog_toys(id),
    quantity         INTEGER NOT NULL CHECK (quantity > 0),
    unit_price_cents INTEGER NOT NULL
);

CREATE INDEX order_items_order_id_idx ON order_items(order_id);

-- The one real SKU that exists today -- matches PowerCoreBLE.ModelType.bikeToyV1
-- on both the app and firmware side.
INSERT INTO catalog_toys (id, name, description, price_cents, currency, is_active)
VALUES (
    'toy.bike-v1',
    'Power Core — Bike Toy',
    'A motion-powered core that wakes up when you ride. Attaches to bikes, scooters, and skateboards.',
    4900,
    'usd',
    true
);
