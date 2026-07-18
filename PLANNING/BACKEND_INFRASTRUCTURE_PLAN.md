# Power Core — Backend & Kubernetes Infrastructure Plan

Design doc for the backend needed to support the **PowerCore Store** (toys
and sound packs), **Agentic Product Support**, and **BLE OTA delivery** of
firmware updates and sound packs to the physical toy. No backend, K8s
manifests, or Docker config exist anywhere in this project today — this is
a from-scratch design, grounded in what the iOS app (`IOS-APP-CODE/`) and
firmware (`DEVICE-FIRMWARE/`) actually do right now, not an aspirational
version of either.

## 0. What the existing code actually supports today

Read directly rather than assumed, since it changes what's actually left to build:

- **iOS app.** `ContentView.swift`'s `TabView` has five tabs; `StoreView` and
  `SoundLibraryView` are fully implemented but not presented anywhere.
  `StoreManager.swift` calls `product.purchase()` with no `appAccountToken`
  — there is no identity linkage to reconcile a purchase against. `SoundPack.swift`'s
  `builtIns` has exactly two entries; none of `StoreManager`'s three hardcoded
  product IDs correspond to any catalog entry anywhere — the paid-pack catalog
  doesn't exist yet even as static data. Bundle ID is `com.powercore.toys.app`.
- **BLE contract** (`FirmwareContract/`). A clean, versioned 7-characteristic
  GATT design that already anticipates future needs — `KnownDevice.swift`
  carries a comment scaffolding a future server-synced ownership model, and
  `BLEConstants.swift`'s `minimumFirmwareForEncounterMode` establishes a
  version-gating pattern this plan reuses for DFU/feature gating.
- **Firmware** (`DEVICE-FIRMWARE/`, nRF52840 Seeed XIAO Sense, PlatformIO +
  Arduino). No BLE code at all. The two audio samples are compiled directly
  into program flash via `tools/wav_to_c.py`; there is no runtime-writable
  audio storage. `platformio.ini`'s `upload_command` shells out to copy a
  `.uf2` onto a mounted USB drive — flashing is 100% manual today. The
  Adafruit nRF52 bootloader family (Nordic-Secure-DFU-compatible, dual-bank,
  UF2-capable) is the toolchain already in play, though the Seeed XIAO
  Sense ships its own factory bootloader build rather than the generic
  PlatformIO package — relevant to the signing-key discussion in §4.1.
- The user's local machine already has OrbStack (`~/.orbstack/k8s`), `.kube`,
  and `.docker` configured — local K8s dev is available, nothing is deployed
  to it yet.

Everything below is designed against this actual state.

## 1. Guiding principles

1. **Consolidate services aggressively.** A small team building a
   prototype-stage product does not need a catalog microservice, an orders
   microservice, an entitlements microservice, and an accounts microservice
   as four separate deployables — that's four deployment pipelines and four
   places a schema can drift, for one tightly-coupled relational domain.
   Commerce and identity are collapsed into one service (§2.1).
2. **Split only where the runtime shape genuinely differs.** The support
   agent is the one deliberate split, because it has a different traffic
   pattern (bursty, streaming), a different failure mode (LLM latency/cost),
   and — the real reason — needs a narrower credential than the commerce
   service. That's an architectural reason, not a style preference.
3. **Object storage and CDN are infrastructure, not services.** No bespoke
   asset service — S3-compatible storage plus presigned URLs from `core-api`
   covers firmware images and sound-pack assets completely.
4. **Stay provider-portable by construction.** Every stateful dependency
   (Postgres, Redis, object storage) is addressed through a standard
   connection string or S3 endpoint, never a provider SDK. Every K8s
   primitive used is vanilla — nothing EKS/GKE/AKS-specific.
5. **Reuse the app's own existing extension points.** `KnownDeviceStore`'s
   server-sync seam, `minimumFirmwareForEncounterMode`'s version-gating
   pattern, and `SoundOwnership`'s separation of "purchased" from
   "installed" are all built into, not around.
6. **Never trust the client for anything that costs money or grants access.**
   Every entitlement is re-verified server-side against Apple's signed data.

## 2. Service inventory

### 2.1 `core-api` — commerce, identity, catalog, release metadata

One deployable, one Postgres schema per bounded concern below, one CI
pipeline — not five separate services:

| Module | Owns |
|---|---|
| `accounts` | Parent identity via Sign in with Apple (`sub` as the durable key); optional child profile alias |
| `devices` | Server-side mirror of `KnownDevice` — serial, model, firmware version, owning account — populated by an opt-in sync from `KnownDeviceStore` |
| `catalog` | Physical toy SKUs and sound-pack definitions (replaces the static `SoundPack.builtIns` array for paid packs) |
| `orders` | Cart, checkout, payment-provider webhook intake, shipping status |
| `entitlements` | Sound-pack ownership, reconciled from Apple (§3) |
| `releases` | Firmware release metadata and sound-pack asset metadata — the OTA release train (§4) |
| `internal` | A separate `/internal/v1` route group, service-token-authenticated, callable only by `support-agent-api` — read access to the above plus "propose an action" write endpoints (§5) |

These modules share one consistent invariant ("what does account X own, and
what can it do") and are read/written together inside normal request flows
(checkout touches catalog+orders+accounts in one transaction). Splitting
them means distributed transactions or eventual-consistency hacks for what
is, at this scale, one bounded context. `/internal/v1` is the one hard
boundary drawn here, because it's a security property, not a convenience.

**Runtime:** TypeScript on Node.js, kept uniform across `core-api`,
`core-worker`, and `support-agent-api`. Apple's official
`app-store-server-library` and the Anthropic TypeScript SDK are both
first-class on Node, and one language minimizes the tax on a small team.
Python/FastAPI is an equally valid alternative if the team's bench favors
it — pick one and stay uniform.

### 2.2 `core-worker` — same image, different entrypoint

Not a separate codebase — the same `core-api` container image run as a
second Deployment (queue consumer) plus a `CronJob` for scheduled work:

- App Store Server Notification processing (the webhook handler in
  `core-api` verifies the signature and enqueues immediately; the worker
  does the idempotent upsert — Apple retries delivery, so this write must
  be safe to run twice)
- Order fulfillment step transitions
- "New firmware/sound-pack release published" → APNs push fanout
- Nightly `CronJob`: re-pull entitlement state from Apple's App Store
  Server API as belt-and-suspenders reconciliation in case a webhook was
  ever missed

### 2.3 `support-agent-api` — isolated by design

Its own deployable, because it holds an Anthropic API key and drives a
general-purpose LLM that a confused or adversarial prompt could steer — it
must not be able to reach the commerce database directly. It only talks to
`core-api`'s `/internal/v1` surface over a service-scoped token that
literally cannot call a mutating endpoint. Full design in §5.

### 2.4 Asset storage — infrastructure, not a service

S3-compatible object storage: MinIO in the local/dev cluster, any
S3-compatible provider in production (S3, R2, B2, GCS-with-compat) —
swapped via config. Holds firmware DFU zips and sound-pack master audio
assets. `core-api` issues short-lived presigned URLs, permission-checked
against `entitlements` for sound packs (firmware stays ungated — there's
no reason to paywall bug fixes). No CDN in front initially; add one only if
download volume actually warrants it (§7 Phase 7).

### 2.5 Deliberately not built

No standalone notification service (folded into `core-worker`), no API
gateway product (ingress-nginx + app-level auth covers two backend
services), no vector database for support docs (§5 — a handful of markdown
files fit in a system prompt), no message broker heavier than Redis (Kafka
would be solving a scale problem this product doesn't have).

## 3. Entitlement reconciliation

This closes the concrete gap the code review surfaced: `StoreManager`
purchases today can never be reconciled to anything, because
`purchase()` never sets `appAccountToken` — there'd be nothing to link an
Apple transaction to a Power Core identity even if a backend existed. This
is the first fix, not an afterthought.

**Identity anchor:** Sign in with Apple, nothing else, for v1. No password
reset infrastructure, no email verification flow, and it's the natural
pairing for `appAccountToken` — Apple designed the two to work together for
exactly this reconciliation problem. `accounts` is keyed on Apple's stable
`sub`.

**Dual-path reconciliation** (both, deliberately — this is resilience, not
redundant-for-its-own-sake):

1. **On-device confirmation (fast path).** Immediately after
   `StoreManager`'s existing `checkVerified(result)` succeeds, add one call:
   `POST /v1/entitlements/confirm` with the transaction's
   `jwsRepresentation`. `core-api` independently re-verifies that JWS
   against Apple's published root certificate chain (via
   `app-store-server-library`) — it never trusts the client's claim, only
   Apple's signature. Gives the UI an entitlement the instant a purchase
   completes.
2. **App Store Server Notifications V2 (durable path).**
   `POST /v1/webhooks/appstore`, same JWS verification — the source of
   truth for anything that doesn't originate from foreground activity:
   refunds, revocations, family-sharing changes. Without this path, a
   refund issued while the app isn't running would leave a pack "owned"
   forever.

**`entitlements` table:** `account_id, sound_pack_id, apple_original_transaction_id,
apple_product_id, status (active|revoked|refunded), source (iap|promo),
granted_at, revoked_at`. `promo` exists from day one because it's also how
the support agent comps a pack after human approval (§5) — no separate code
path needed later.

**Closing the ownable/downloadable gap concretely:**

- `GET /v1/catalog/sound-packs` returns
  `id, name, appleProductId, previewAssetUrl, masterAssetUrl (presigned, entitlement-gated), priceDisplay, compatibleSlots`
  — replaces `SoundPack.swift`'s static array for paid packs; built-ins stay
  local since they ship with the app.
- `StoreManager.productIDs` stops being a hardcoded array and comes from
  that same catalog call — adding a paid pack becomes an App Store Connect +
  backend change, never an app binary release.
- `GET /v1/entitlements` (authenticated) returns owned pack IDs.
  `SoundLibraryView`'s "Your Sounds" placeholder becomes: fetch entitlements
  ∩ catalog → "Install to toy" → download via presigned URL → the
  **existing, unmodified** `AudioConverter.convertToDeviceFormat` →
  the **existing, unmodified** `BLEManager.uploadAudio`. The entire on-device
  audio pipeline needs zero changes for store-bought packs — only account/
  entitlement plumbing and wiring the view into the tab bar are new.

## 4. OTA — firmware and sound packs are genuinely different problems

### 4.1 Firmware updates

**Free from the Adafruit nRF52 bootloader already on this board:** the
entire Nordic Secure DFU handshake, flash write-and-verify state machine,
CRC checking, and — for a kids' product where a bricked toy is a real
support cost — dual-bank update-with-rollback. It accepts the standard
Nordic DFU zip format unchanged; UF2 mass-storage flashing stays available
as a bench recovery path.

**Genuinely new work, roughly ordered by size:**

1. **BLE bring-up on the firmware.** The real prerequisite — not just for
   DFU, but for sound packs (§4.2) and the entire Live Status/Device Info
   contract the app was already built against. This means implementing the
   Power Core GATT service using Adafruit's Bluefruit nRF52 library per
   `FirmwareContract/POWERCORE_BLE_PROTOCOL.md`. Already scoped as Phase 2
   of `IMPLEMENTATION_PLAN.md` — this plan confirms it as the shared unlock
   for both OTA halves and sequences accordingly (§6).
2. **Buttonless-DFU trigger.** Once BLE exists, add Adafruit's `BLEDfu`
   service (already bundled with the Arduino core) to reboot into the
   bootloader's DFU mode on write — genuinely close to "a few lines."
3. **Signing-mode verification (open question, flagged not assumed away).**
   The Seeed XIAO Sense's *factory* bootloader needs confirming as
   signed-DFU-only or unsigned/legacy-accepting. If unsigned, that's a real
   gap for a kids' product — anyone who can BLE-connect could push arbitrary
   firmware. Closing it means generating a DFU signing keypair and
   configuring the bootloader to check against it, before the first
   customer-facing release (not necessarily before Phase 3/5 development).
4. **Build/release pipeline.** CI step producing a signed DFU zip
   (`adafruit-nrfutil dfu genpkg` or Nordic's `nrfutil`) from the signing
   key in step 3, published to `core-api`'s release module and object
   storage.
5. **iOS integration — a second, separate BLE flow, not an extension of
   `BLEManager`.** DFU speaks the bootloader's own Nordic DFU GATT service,
   entirely distinct from the Power Core custom service `BLEManager`
   already speaks — conflating them is an easy mistake. A new
   `FirmwareUpdateManager` wraps Nordic's official iOS DFU library
   (Swift Package Manager). Generalize
   `BLEConstants.minimumFirmwareForEncounterMode`'s pattern into a
   compatibility check the release-metadata endpoint drives.
6. **Backend.** `firmware_releases` table:
   `version (major/minor/patch), min_app_version, changelog, object_storage_key, sha256, published_at, is_mandatory`.
   `GET /v1/firmware/latest?model=bikeToyV1&current=1.2` returns whether an
   update exists, a presigned download URL, changelog, mandatory flag.

**Net assessment:** the protocol-level heavy lifting (secure image writing,
dual-bank safety, resumable transfer) is free. What's not free is BLE
bring-up on the firmware (also required for sound packs — not "DFU tax"
specifically), the signing-key/build pipeline, and the iOS DFU integration
as its own flow. This phase genuinely requires physical hardware, which is
why it's sequenced last among the product-feature phases (§6).

### 4.2 Sound packs over BLE

Today the firmware plays exactly two samples, both baked in at compile
time — no runtime-writable audio storage exists. The app-side transfer
protocol (audio-chunk, transfer-control, active-sound-slot characteristics,
the wire formats in `BLEConstants.swift`, `BLEManager.uploadAudio`'s full
begin/chunk/end state machine) is **already completely implemented** on the
iOS side and does nothing today only because there's no firmware on the
other end.

**What's needed before this works at all:**

1. **QSPI flash driver + slot table.** The XIAO nRF52840 Sense has 2MB of
   external QSPI flash, separate from the nRF52840's own program flash
   where the two built-ins live. Needs a driver (Adafruit's nRF52 Arduino
   core ships flash libraries) and a small fixed-size directory (slot ID →
   offset, length, format tag, CRC32) in a reserved QSPI region — built-ins
   stay in code flash as a permanent fallback so a corrupted custom-slot
   table never leaves the toy silent.
2. **Wire the already-defined characteristics to real storage.**
   `beginUpload(slot, totalSamples)` → erase/allocate a scratch region →
   each chunk write appends + updates a running CRC → `endUpload` verifies
   the CRC and atomically publishes into the slot table (or notifies
   `error` on mismatch). Bounded, straightforward logic once BLE exists.
3. **Playback engine change.** `audio_tick()`'s `#if HAS_PCM_AUDIO` branch
   needs to become slot-indirected: play whatever `activeSoundUUID`
   currently selects, from code flash (built-ins) or the QSPI slot table
   (custom) — the characteristic already exists and is already fully
   read/write-supported in `BLEManager`; it just has no firmware-side
   backing store to select between today.
4. **Wear-leveling is explicitly not worth building for v1.** At this usage
   pattern (a kid changing sounds a few times a week), naive erase-and-
   rewrite is fine. What *is* worth building: atomic write semantics
   (scratch region → verify → swap a single active-slot pointer) so a kid
   yanking the toy mid-transfer — an expected failure mode — never corrupts
   an already-working slot.
5. **Backend connection.** `sound_packs` catalog entries point to a master
   asset in object storage. The app downloads via the presigned,
   entitlement-gated URL from §3 and runs it through the exact same
   `AudioConverter`/`BLEManager.uploadAudio` pipeline already written for
   user-imported clips — store-bought and user-imported sounds are the same
   code path from the app's perspective.

**Net assessment:** firmware-storage-bounded, not BLE-protocol-bounded —
the protocol already exists end-to-end. Once BLE bring-up (§4.1 item 1) is
done, sound-pack delivery is meaningfully cheaper to finish than DFU.

## 5. Agentic product support

**Read access needed:** orders/shipping status, entitlements, device
registry (serial/model/firmware/pairing history), and product/protocol
docs. The doc corpus (`POWERCORE_BLE_PROTOCOL.md` plus a small curated FAQ)
is currently a handful of files — deliberately no vector DB/RAG pipeline at
this size; concatenate into the system prompt or expose a trivial
`read_doc(name)` tool. Revisit only if the corpus grows enough that
context-stuffing becomes unwieldy — a real threshold, not today's problem.

**Explicit non-goal:** the app does not stream continuous device telemetry
to the backend. `GameState` is 100% local/`UserDefaults` today, and the
existing privacy posture (the encounter-event payload already deliberately
strips name/account/GPS/permanent-serial) argues for keeping it that way.
"Device diagnostics" as a support input should be a new, narrow,
**user-initiated** action — an explicit "Share diagnostics with support"
that uploads a point-in-time snapshot only when a support conversation
starts, never an always-on stream. Consistent with the privacy-by-default
language already in `IMPLEMENTATION_PLAN.md` Phase 6.

**Isolation boundary — enforced at the credential layer, not by prompting:**

- **Freely allowed:** read orders, entitlements, device registry/shared
  diagnostics, FAQ/protocol docs, firmware/sound-pack release status; draft
  a reply; create/update a support-conversation record.
- **Approval-gated:** refunds, replacement units, comping an entitlement
  (reuses `entitlements.source = 'promo'` from §3 — not a new code path,
  just a new writer), address edits, order cancellation.

Concretely: the agent's tool set includes `propose_refund(order_id, amount, reason)`,
not `issue_refund`. Calling it writes a `support_actions` row with
`status = pending_approval` — it does not touch the real mutation endpoint.
A human approves (initially a simple internal review view or a signed
approve-link notification), which then triggers the real write through
`core-api`'s normal authenticated endpoint. `support-agent-api` holds a
service token scoped read+propose-only; only a separate, more tightly held
credential can call the real mutating endpoints — even a fully compromised
or badly-prompted agent session cannot issue a refund, because the
capability doesn't exist in its credential, not just its instructions.

**Built on:** Claude API (Messages API) with a custom tool set via the Tool
Runner, inside `support-agent-api` as a normal containerized service in the
same cluster — not Managed Agents. This tool surface is a handful of
narrow, typed calls into `core-api`'s internal API, not a sandboxed coding
agent, so Managed Agents' value-add (hosted loop + sandboxed bash/file
container) doesn't apply here and would mix a different execution model
into an otherwise-uniform stack. **Model: Claude Opus 4.8** for the
conversational/tool-calling loop — this touches money and kids' data and
needs to reliably judge when *not* to act autonomously; a cheap
pre-classification/triage step (Claude Haiku 4.5) is a reasonable future
optimization once support volume makes routing cost material, not a v1
requirement.

Conversation transcripts persist to Postgres (a `support` schema, same
instance as `core-api` — logically separated, physically consolidated) for
audit and quality review, with the same restraint on child-identifying
detail the encounter-event design already models.

## 6. Kubernetes shape

### 6.1 Namespaces

```
powercore            # core-api, core-worker, support-agent-api,
                      # postgres, redis, minio (dev only)
ingress-nginx         # shared cluster infra (upstream Helm chart)
cert-manager          # shared cluster infra (upstream Helm chart)
```

One namespace per environment (`powercore` locally on OrbStack,
`powercore-staging`/`powercore-prod` as the same Helm release with
different values) — separate clusters only earn their overhead if
compliance/blast-radius needs show up later, which they haven't yet.

### 6.2 Stateless vs. stateful

| Component | Shape | Datastore |
|---|---|---|
| `core-api` | Stateless Deployment (2+ replicas even in dev) | — |
| `core-worker` | Stateless Deployment (queue consumer) + `CronJob` | — |
| `support-agent-api` | Stateless Deployment | — |
| Postgres | Relational — the correct default for accounts/catalog/orders/entitlements/devices/releases/support. One instance, two schemas (`commerce`, `support`) — the schema split is what makes a future physical split cheap, without paying for it today. |
| Redis | Queue + cache, one piece of infra covering both roles — a dedicated broker would solve a scale problem this product doesn't have. |
| Object storage | S3-compatible — MinIO in dev, any S3-compatible provider in prod. |

Postgres/Redis run as StatefulSet+PVC (or a lightweight operator like
CloudNativePG) in dev; production migration is a connection-string swap to
a managed instance, never a code change.

### 6.3 Ingress

Single ingress-nginx controller, TLS via cert-manager (Let's Encrypt),
path-based routing: `/v1/*` → `core-api`, `/v1/support/*` →
`support-agent-api` (Server-Sent Events for incremental agent responses —
simpler than WebSockets for what's fundamentally one-directional
server→client streaming). No API gateway product for two backend services
and a small team. Auth: bearer JWT validated at the app layer.

### 6.4 Secrets

K8s Secrets directly in dev; `sealed-secrets` or `external-secrets-operator`
once there's a shared/staging cluster. Inventory, named so nothing is
discovered late: Postgres/Redis credentials; Anthropic API key
(`support-agent-api` only, never given to `core-api`); App Store Connect
API key (`.p8` + key ID + issuer ID); APNs auth key; **DFU firmware signing
private key** (the most sensitive secret in the system — a leak here is
"malicious firmware on a kids' toy," not a data breach, and should be
scoped separately from everything else); object storage access keys; TLS
(cert-manager-managed, never handled manually).

### 6.5 Directory shape

Helm over Kustomize — this team wants per-environment replica counts,
resource limits, hostnames, and secret references, exactly Helm's
`values.yaml` sweet spot, and it works identically against OrbStack and any
real cluster later.

```
infra/helm/powercore/
  Chart.yaml
  values.yaml                # shared defaults
  values-dev.yaml             # OrbStack: 1 replica, in-cluster minio/postgres/redis
  values-staging.yaml
  values-prod.yaml            # managed datastores, multiple replicas, HPA on
  charts/                     # dependencies: postgresql, redis, minio (dev only)
  templates/
    core-api/deployment.yaml
    core-api/service.yaml
    core-api/hpa.yaml
    core-worker/deployment.yaml
    core-worker/cronjob-reconcile.yaml
    support-agent-api/deployment.yaml
    support-agent-api/service.yaml
    ingress.yaml
    configmap.yaml
    migrations-job.yaml        # Helm pre-upgrade hook: run DB migrations before rollout
```

Every Deployment gets readiness/liveness probes and explicit resource
requests/limits from day one. HPA is defined but effectively inert at 1-2
replicas in dev/staging — meaningful once there's real traffic (Phase 7).

### 6.6 Scaling from OrbStack to a real deployment

The point of the choices above: this transition is a `values-*.yaml` swap
and a context change, not a rewrite. Container images built once via a
standard multi-stage Dockerfile per service, pushed to any OCI registry
(parameterized in Helm values); datastore endpoints are config, not code;
every K8s primitive used works unchanged on OrbStack, k3s, or any managed
offering. CI (GitHub Actions) builds images and runs
`helm upgrade --install` against the target context.

## 7. Phasing

Ordered by value unblocked per unit of risk, with the hardware-dependency
cliff called out explicitly.

**Phase 0 — Foundations. Done, verified live.** `BACKEND-CODE/infra/helm/powercore/`
deploys Postgres, Redis, and MinIO on OrbStack; `core-api` has health/ready
checks and a migration runner (running as an initContainer, not a
pre-install Helm hook — a hook runs before Postgres itself would exist on
a fresh install). Actually built (`docker build`) and deployed
(`helm install`) against a real local OrbStack cluster while writing this,
which caught three real bugs (a TS type error, the hook-ordering issue
just described, and `tsc` not copying `.sql` migration files into `dist/`)
that reading the code alone didn't surface — see `BACKEND-CODE/README.md`.
ingress-nginx/cert-manager not yet added (not needed until there's a real
domain/TLS target). *Demonstrable, and demonstrated: all pods
Running/Completed, `/healthz` and `/readyz` both return 200 through a
`kubectl port-forward`.*

**Phase 1 — Accounts, entitlement reconciliation, wire up existing UI. Code
complete, not end-to-end tested** (no live Apple Developer credentials in
this environment — see below). Sign in with Apple (`AccountManager.swift`,
Keychain-backed session token, distinct from the rest of the app's
UserDefaults convention since a bearer credential is more sensitive than
game state); dual-path reconciliation (§3) implemented in
`entitlements.ts` (confirm endpoint + App Store Server Notifications
webhook) and `worker.ts` (nightly reconciliation, manually triggered once
via `kubectl create job --from=cronjob` and confirmed it runs cleanly);
`StoreManager` sets `appAccountToken` and fetches its catalog from
`core-api` instead of a hardcoded array; `StoreView` reachable via
`SoundLibraryView`'s "Get More Sounds" button, `SoundLibraryView` itself
now reachable via a "Sound Library" button in `DeviceConnectView`'s
connected-core screen (a tab-bar slot felt like too much real estate for a
5-tab kids' app; a drill-down from the existing device-management sheet
fit the rest of the app's navigation pattern better). Real "Your Sounds"
list wired to the backend's `owned` flag; installing a store-bought pack
reuses `AudioConverter`/`BLEManager.uploadAudio` unchanged, exactly as
planned. **What's not verified:** the actual Sign in with Apple / StoreKit
purchase / webhook flow end to end, since that needs a real Apple
Developer Program membership, App Store Connect API key, and the "Sign in
with Apple" capability added in Xcode (checklist in `StoreManager.swift`'s
header comment) — none of which exist in this environment.

**Phase 2 — Physical toy commerce. Code complete, verified live on
OrbStack, not end-to-end tested** (no real Stripe account in this
environment — same shape of gap as Phase 1's Apple credentials).
Payment-provider decision made: **Stripe Checkout** (hosted page), not
Stripe Elements or a full platform like Shopify — this service never
touches raw card data, and the storefront itself is `WEB-APP-CODE`'s
landing page rather than something bought wholesale. `catalog_toys`,
`orders`, `order_items` migrated in; `GET /v1/catalog/toys` is
deliberately public (unlike the sound-pack catalog, browsing physical
toys shouldn't require an account); `POST /v1/orders/checkout` supports
**guest checkout** on purpose — buying a toy shouldn't force account
creation — optionally linking to an account if the buyer has a valid
session. Order status reconciled via a `checkout.session.completed` /
`charge.refunded` webhook, never created by it, so a retried delivery is
a safe no-op re-application.

Rebuilding and redeploying this to OrbStack to verify it surfaced two
real Express + Stripe bugs, both fixed: an unscoped `express.raw()` for
the webhook's signature check would have consumed every request's body
stream before `express.json()` ever ran, breaking JSON parsing on every
other route in the file (fixed by scoping the raw parser to the exact
webhook path); and mounting a sub-router at `/v1/webhooks/stripe` while
that router also declared the same full path internally would have
required a client to POST to `/v1/webhooks/stripe/v1/webhooks/stripe`
(fixed by making the sub-router's route `/`, since Express strips the
mount prefix before routing into it). Verified live: public catalog
returns real seed data, checkout correctly 400s on an unknown toy id
before ever calling Stripe, `/v1/orders` correctly 401s signed-out, and
the webhook correctly 400s on a missing/invalid signature rather than
crashing — all exactly as designed, just not the real Stripe payment
flow itself. *Demonstrable, pending Stripe test-mode credentials: place a
sandbox order end-to-end, watch it move through statuses.*

**Phase 3 — Firmware BLE bring-up.** The hinge point: implement the Power
Core GATT service on the firmware — Device Info, Live Status, active-sound-
slot at minimum. Physical hardware becomes the bottleneck here, and it's
the shared prerequisite for both remaining OTA phases — also literally the
next unimplemented phase of `IMPLEMENTATION_PLAN.md`, so this is confirmed
sequencing, not new scope. *Demonstrable: the app connects to a real toy
and displays live battery/motion/speed data.*

**Phase 4 — Sound packs over BLE, end to end.** Firmware: QSPI slot table +
wiring transfer characteristics to real storage; playback reads from the
slot table. Backend: master assets in object storage. iOS: Phase 1's
"Install to toy" now has a real device. *Demonstrable: buy a pack, install
it to a physical toy, hear it play.*

**Phase 5 — Firmware DFU.** The highest hardware-risk phase, sequenced last
on purpose: `BLEDfu` integration, signing-key/bootloader verification,
signed-zip build pipeline, Nordic DFU library on iOS as its own flow,
min-app-version gating. *Demonstrable: push a firmware update over BLE to a
physical toy, confirm it boots the new version cable-free.*

**Phase 6 — Agentic product support.** `support-agent-api`, tool
definitions against `core-api`'s internal surface, in-app conversation
entry point, proposal+approval flow. Depends only on Phase 1
(entitlements/accounts) and Phase 2 (orders) — not on Phases 3–5, so it can
run in parallel with firmware work given spare bandwidth. *Demonstrable:
ask "where's my order" or "is a firmware update available," get a
correctly grounded answer; run a refund proposal through approval.*

**Phase 7 — Production hardening.** Move from OrbStack to a chosen cloud
target, managed Postgres/Redis/object storage, `sealed-secrets`/
`external-secrets-operator`, structured-log observability, staged firmware
rollout percentages, a CDN if download volume warrants it.

## Critical files

- `IOS-APP-CODE/PowerCoreApp/Store/StoreManager.swift` — `appAccountToken`,
  confirm-endpoint call, backend-driven product IDs (§3)
- `IOS-APP-CODE/PowerCoreApp/Views/ContentView.swift` — where
  `StoreView`/`SoundLibraryView` get wired into the `TabView` (Phase 1)
- `IOS-APP-CODE/PowerCoreApp/Bluetooth/BLEConstants.swift` and
  `BLEManager.swift` — the BLE contract and transfer pipeline both OTA
  halves extend (§4)
- `FirmwareContract/POWERCORE_BLE_PROTOCOL.md` and
  `powercore_ble_protocol.h` — the shared firmware/app contract
- `DEVICE-FIRMWARE/src/main.cpp` and `platformio.ini` — where BLE bring-up,
  QSPI slot storage, and the DFU build-pipeline changes land (§4, Phases 3–5)
