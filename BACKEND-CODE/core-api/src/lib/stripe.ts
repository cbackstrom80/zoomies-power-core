// Stripe Checkout (hosted page) for physical-toy orders -- chosen over
// building custom card-collection UI (Stripe Elements) so this service
// never touches raw card data, and over a full platform like Shopify
// since the storefront itself is WEB-APP-CODE's landing page, not
// something being bought wholesale. See PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md.
import Stripe from "stripe";

let cachedClient: Stripe | undefined;

export function stripeClient(): Stripe {
  if (cachedClient) return cachedClient;
  const secretKey = process.env.STRIPE_SECRET_KEY;
  if (!secretKey) throw new Error("STRIPE_SECRET_KEY is not set");
  cachedClient = new Stripe(secretKey);
  return cachedClient;
}
