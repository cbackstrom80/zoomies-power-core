import { Router } from "express";
import { z } from "zod";
import { pool, withTransaction } from "../db.js";
import { optionalAccount, requireAccount } from "../lib/auth.js";
import { stripeClient } from "../lib/stripe.js";
import type Stripe from "stripe";

export const ordersRouter = Router();

// Separate router, mounted separately in index.ts with express.raw()
// *before* the app-wide express.json() -- Stripe's webhook signature is
// computed over the exact raw request bytes, so this route must never go
// through JSON body-parsing. Keeping it out of ordersRouter (which the
// rest of this file's json-bodied routes use) makes that mounting
// requirement impossible to accidentally undo by reordering ordersRouter
// itself later.
export const stripeWebhookRouter = Router();

interface ToyRow {
  id: string;
  name: string;
  price_cents: number;
  currency: string;
}

const checkoutSchema = z.object({
  items: z
    .array(z.object({ toyId: z.string().min(1), quantity: z.number().int().min(1).max(10) }))
    .min(1),
});

// Guest checkout on purpose (optionalAccount, not requireAccount) -- see
// the migration's header comment. The order row is created here, in
// 'pending' status, using Stripe's own session id as the join key; the
// webhook below only ever transitions it, never creates it, so a
// duplicate/retried webhook delivery has nothing to double-create.
ordersRouter.post("/v1/orders/checkout", optionalAccount, async (req, res) => {
  const parsed = checkoutSchema.safeParse(req.body);
  if (!parsed.success) {
    res.status(400).json({ error: "invalid request", details: parsed.error.flatten() });
    return;
  }

  const successUrl = process.env.STRIPE_SUCCESS_URL;
  const cancelUrl = process.env.STRIPE_CANCEL_URL;
  if (!successUrl || !cancelUrl) {
    res.status(500).json({ error: "checkout is not configured" });
    return;
  }

  const toyIds = parsed.data.items.map((item) => item.toyId);
  const { rows: toys } = await pool.query<ToyRow>(
    "SELECT id, name, price_cents, currency FROM catalog_toys WHERE id = ANY($1) AND is_active = true",
    [toyIds]
  );
  const toyById = new Map(toys.map((toy) => [toy.id, toy]));

  const missing = toyIds.filter((id) => !toyById.has(id));
  if (missing.length > 0) {
    res.status(400).json({ error: `Unknown or inactive toy id(s): ${missing.join(", ")}` });
    return;
  }

  const currency = toys[0].currency;
  if (toys.some((toy) => toy.currency !== currency)) {
    // Not a real limitation, just not needed yet -- every SKU today is USD.
    res.status(400).json({ error: "Mixed-currency orders are not supported yet" });
    return;
  }

  const lineItems: Stripe.Checkout.SessionCreateParams.LineItem[] = parsed.data.items.map((item) => {
    const toy = toyById.get(item.toyId)!;
    return {
      quantity: item.quantity,
      price_data: {
        currency: toy.currency,
        unit_amount: toy.price_cents,
        product_data: { name: toy.name },
      },
    };
  });

  const totalCents = parsed.data.items.reduce(
    (sum, item) => sum + toyById.get(item.toyId)!.price_cents * item.quantity,
    0
  );

  const session = await stripeClient().checkout.sessions.create({
    mode: "payment",
    line_items: lineItems,
    success_url: successUrl,
    cancel_url: cancelUrl,
    shipping_address_collection: { allowed_countries: ["US"] },
    client_reference_id: req.accountId,
  });

  await withTransaction(async (client) => {
    const orderResult = await client.query<{ id: string }>(
      `INSERT INTO orders (account_id, email, status, stripe_checkout_session_id, total_cents, currency)
       VALUES ($1, $2, 'pending', $3, $4, $5)
       RETURNING id`,
      [req.accountId ?? null, session.customer_details?.email ?? "pending@checkout", session.id, totalCents, currency]
    );
    const orderId = orderResult.rows[0].id;

    for (const item of parsed.data.items) {
      const toy = toyById.get(item.toyId)!;
      await client.query(
        "INSERT INTO order_items (order_id, toy_id, quantity, unit_price_cents) VALUES ($1, $2, $3, $4)",
        [orderId, toy.id, item.quantity, toy.price_cents]
      );
    }
  });

  res.status(200).json({ checkoutUrl: session.url });
});

ordersRouter.get("/v1/orders", requireAccount, async (req, res) => {
  const { rows } = await pool.query(
    "SELECT id, status, total_cents, currency, created_at FROM orders WHERE account_id = $1 ORDER BY created_at DESC",
    [req.accountId]
  );
  res.status(200).json({ orders: rows });
});

// Stripe requires the *raw* request body to verify a webhook's signature --
// mounted with express.raw() in index.ts, registered before the app-wide
// express.json() so the body reaches this handler unparsed. Only ever
// transitions an order's status; never creates one (the checkout endpoint
// above already did, in 'pending' status), so a retried delivery is a
// safe no-op re-application of the same status.
// Mounted at "/v1/webhooks/stripe" in index.ts (app.use strips that
// prefix before routing here), so this is "/" -- not the full path again.
stripeWebhookRouter.post("/", async (req, res) => {
  const signature = req.header("stripe-signature");
  const webhookSecret = process.env.STRIPE_WEBHOOK_SECRET;
  if (!signature || !webhookSecret) {
    res.status(400).json({ error: "missing signature or webhook secret" });
    return;
  }

  let event: Stripe.Event;
  try {
    event = stripeClient().webhooks.constructEvent(req.body, signature, webhookSecret);
  } catch (err) {
    res.status(400).json({ error: `invalid signature: ${(err as Error).message}` });
    return;
  }

  switch (event.type) {
    case "checkout.session.completed": {
      const session = event.data.object as Stripe.Checkout.Session;
      await pool.query(
        `UPDATE orders
         SET status = 'paid', stripe_payment_intent_id = $2, shipping_address = $3, updated_at = now()
         WHERE stripe_checkout_session_id = $1`,
        [
          session.id,
          typeof session.payment_intent === "string" ? session.payment_intent : session.payment_intent?.id ?? null,
          session.shipping_details ? JSON.stringify(session.shipping_details) : null,
        ]
      );
      break;
    }
    case "charge.refunded": {
      const charge = event.data.object as Stripe.Charge;
      const paymentIntentId = typeof charge.payment_intent === "string" ? charge.payment_intent : charge.payment_intent?.id;
      if (paymentIntentId) {
        await pool.query(
          "UPDATE orders SET status = 'refunded', updated_at = now() WHERE stripe_payment_intent_id = $1",
          [paymentIntentId]
        );
      }
      break;
    }
    default:
      break;
  }

  res.status(200).json({ received: true });
});
