import "dotenv/config";
// Patches Express 4 so a rejected promise inside an async route handler
// reaches the error middleware below instead of hanging the request --
// Express 4 only forwards synchronous throws / explicit next(err) calls
// on its own, and every route handler in this service is async.
import "express-async-errors";
import express from "express";
import { accountsRouter } from "./routes/accounts.js";
import { catalogRouter } from "./routes/catalog.js";
import { entitlementsRouter } from "./routes/entitlements.js";
import { healthRouter } from "./routes/health.js";
import { ordersRouter, stripeWebhookRouter } from "./routes/orders.js";
import { toysRouter } from "./routes/toys.js";

const app = express();

app.use(healthRouter);

// Mounted at this exact path, with a raw body parser, before the app-wide
// express.json() below -- Stripe's webhook signature is computed over the
// exact raw request bytes, so this route must never go through JSON
// parsing. Scoped to the specific path (not a bare app.use()) because an
// unscoped express.raw() would consume every request's body stream before
// express.json() ever saw it, breaking every other JSON route in this
// file -- a request body can only be read once.
app.use("/v1/webhooks/stripe", express.raw({ type: "application/json" }), stripeWebhookRouter);

app.use(express.json());

app.use(accountsRouter);
app.use(catalogRouter);
app.use(entitlementsRouter);
app.use(ordersRouter);
app.use(toysRouter);

// Centralized error handler -- anything a route handler throws (including
// a rejected async handler, since Express 5-style wrapping isn't in play
// here on Express 4) lands here instead of crashing the process or hanging
// the request.
app.use((err: unknown, _req: express.Request, res: express.Response, _next: express.NextFunction) => {
  console.error(err);
  res.status(500).json({ error: "internal error" });
});

const port = Number(process.env.PORT ?? 8080);
app.listen(port, () => {
  console.log(`core-api listening on :${port}`);
});
