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

const app = express();
app.use(express.json());

app.use(healthRouter);
app.use(accountsRouter);
app.use(catalogRouter);
app.use(entitlementsRouter);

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
