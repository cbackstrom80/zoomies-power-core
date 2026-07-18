# Power Core Backend

`core-api` (accounts, catalog, entitlements, physical-toy orders) plus a
self-contained Helm chart (Postgres, Redis, MinIO, core-api, and a nightly
entitlement-reconciliation CronJob). Implements Phase 0-2 of
`../PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md`. This has been built and
deployed for real against a local OrbStack Kubernetes cluster as part of
writing it — the steps below are exactly what was run, not aspirational.

## What's here

```
core-api/           TypeScript/Express service + Postgres migrations
infra/helm/powercore/  Helm chart: Postgres, Redis, MinIO, core-api,
                        core-worker (nightly reconciliation CronJob)
```

Not included yet: `support-agent-api` (Phase 6). Redis is deployed but
nothing in `core-api` uses it yet (webhook processing for both Apple and
Stripe is an idempotent Postgres upsert behind a unique constraint —
simpler than standing up a BullMQ-backed queue for the traffic volume this
actually has right now; revisit if that changes).

## Physical-toy orders (Stripe)

Payment provider is **Stripe Checkout** (hosted page) — chosen over
Stripe Elements (this service should never touch raw card data) or a full
platform like Shopify (the storefront is `WEB-APP-CODE`'s landing page,
not something bought wholesale). `POST /v1/orders/checkout` supports
guest checkout on purpose: buying a toy shouldn't require creating a
Power Core account. To actually test the payment flow (not just the
routes' validation/auth behavior, which works without this):

1. Create a [Stripe](https://dashboard.stripe.com) account, grab test-mode
   keys from `dashboard.stripe.com/test/apikeys` for `STRIPE_SECRET_KEY`.
2. Run `stripe listen --forward-to localhost:8080/v1/webhooks/stripe`
   (Stripe CLI) locally, or create a webhook endpoint in the dashboard
   pointed at your deployment — either way, use the signing secret it
   gives you for `STRIPE_WEBHOOK_SECRET`.
3. Point `STRIPE_SUCCESS_URL`/`STRIPE_CANCEL_URL` at real pages once
   `WEB-APP-CODE` has order-confirmation pages to redirect to.

## Local setup (OrbStack)

1. **Start OrbStack** (Docker + Kubernetes). `kubectl config get-contexts`
   should show an `orbstack` context.
2. **Apple credentials required before entitlement flows work** (sign-in
   and purchases will 401/500 without these — health/readiness checks
   don't need them):
   - Download Apple's Root CA - G3 certificate from
     https://www.apple.com/certificateauthority/ into `core-api/certs/`
     (`.cer`, DER-encoded — see `core-api/certs/README.md`).
   - An App Store Connect API key (Users and Access > Integrations) for
     `APPLE_ISSUER_ID`/`APPLE_KEY_ID`/`APPLE_PRIVATE_KEY`.
3. **Build the image** (OrbStack shares its image cache directly with its
   own K8s cluster — no registry push needed for local dev):
   ```bash
   cd core-api
   docker build -t powercore/core-api:dev .
   ```
4. **Install Helm** if you don't have it: `brew install helm`.
5. **Deploy**:
   ```bash
   cd infra/helm/powercore
   kubectl create namespace powercore
   helm install powercore -n powercore -f values.yaml -f values-dev.yaml . --wait --timeout 3m
   ```
   This also runs `catalog_sound_packs`/etc. migrations automatically —
   they're an initContainer on core-api's own pod (see the comment in
   `templates/core-api/deployment.yaml` for why they're not a separate
   Helm hook Job: a pre-install hook runs *before* the Postgres
   StatefulSet itself exists, so a hook-based migration job has nothing to
   connect to yet on a fresh install).
6. **Verify**:
   ```bash
   kubectl get pods -n powercore   # everything should be Running/Completed
   kubectl port-forward -n powercore svc/powercore-core-api 18080:80 &
   curl http://localhost:18080/healthz   # {"status":"ok"}
   curl http://localhost:18080/readyz    # {"status":"ok"} -- confirms DB connectivity
   ```
7. **Tear down**: `helm uninstall powercore -n powercore && kubectl delete namespace powercore`.

## Local setup (plain Node, no K8s)

```bash
cd core-api
cp .env.example .env   # fill in DATABASE_URL pointing at any local Postgres
npm install
npm run migrate
npm run dev             # or: npm run build && npm start
```

## iOS app connectivity

`IOS-APP-CODE/PowerCoreApp/Networking/APIClient.swift` defaults to
`http://localhost:8080`. Against the Helm deployment, run the
`kubectl port-forward` command from step 6 above and the app (in the
Simulator) will reach it directly. Nothing here is exposed via Ingress
yet (`ingress.enabled: false` in `values-dev.yaml`) — that's a
`values-staging.yaml`/`values-prod.yaml` concern once there's a real
domain and TLS story.

## What was actually caught by building this for real

Worth knowing if you're picking this up: writing this against real library
APIs and then actually building/deploying it (rather than leaving it as
unverified scaffold) surfaced three real bugs that a read-through alone
didn't catch:

1. `worker.ts` didn't guard against Apple's API returning no
   `signedTransactionInfo` — a real TypeScript compile error, not a style
   nit.
2. The Helm chart's migration Job was a `pre-install` hook, which runs
   *before* the release's normal resources (including Postgres itself)
   are created — moved to an initContainer on core-api's pod instead.
3. `tsc` doesn't copy non-`.ts` files, so `src/migrations/*.sql` never
   made it into `dist/` — the build script now copies it explicitly.

All three are fixed in the current code; flagged here as a reminder that
"looks right" and "actually runs" are different bars, especially for
infra code that's rarely unit-tested end to end.

Adding Stripe orders caught two more of exactly this shape:

4. An unscoped `express.raw()` for the webhook's signature check would
   have consumed every request's body stream before `express.json()` ever
   ran — breaking JSON parsing on every other route in the process, not
   just the webhook. Fixed by scoping the raw parser to the exact
   `/v1/webhooks/stripe` path.
5. Mounting the webhook's sub-router at `/v1/webhooks/stripe` while that
   router also declared the same full path internally would have required
   a client to POST to `/v1/webhooks/stripe/v1/webhooks/stripe`. Fixed by
   making the sub-router's own route `/` — Express strips the mount
   prefix before routing into a sub-router, so re-declaring it doubles up.

Both were caught by actually redeploying and curling the new endpoints,
not by reading the code back.
