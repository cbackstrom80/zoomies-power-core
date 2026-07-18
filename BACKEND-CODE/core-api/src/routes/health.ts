import { Router } from "express";
import { pool } from "../db.js";

export const healthRouter = Router();

// Liveness: process is up, no dependencies checked.
healthRouter.get("/healthz", (_req, res) => {
  res.status(200).json({ status: "ok" });
});

// Readiness: process is up AND can reach Postgres -- what the K8s
// readiness probe should use, so a pod isn't sent traffic before its DB
// connection is actually usable.
healthRouter.get("/readyz", async (_req, res) => {
  try {
    await pool.query("SELECT 1");
    res.status(200).json({ status: "ok" });
  } catch (err) {
    res.status(503).json({ status: "unavailable", error: (err as Error).message });
  }
});
