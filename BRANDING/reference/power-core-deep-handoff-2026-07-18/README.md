# Power Core Deep Handoff — 2026-07-18

Source: `power-core-claude-deep-handoff.zip`, a design package built for a
from-scratch Next.js/React rebuild (its own `README.md` says to scaffold a
new app from its `/starter` folder using its mock `/api` and `/schemas`).
That's not what happened here — this repo already has a real SwiftUI app,
a live BLE firmware, and a static marketing page, so only the parts that
transfer directly were kept:

## What was used

- `images/` (5 of the original package's photos) — real product
  photography of one consistent white device across 6 named colorways
  (Ion White, Bubblegum Pop, Rocket Blue, Sunburst, Grape Fizz, Mint
  Burst), far higher fidelity than the earlier ChatGPT reference set.
  Wired into `IOS-APP-CODE`'s Clean Minimal skin (`CoreArtView`) and
  `WEB-APP-CODE/index.html`'s Minimal hero + a new Colorways section —
  see `IOS-APP-CODE/PowerCoreApp/Views/Components/PowerCoreTheme.swift`.
- `tokens/` (all 7 JSON files, verbatim) — colors, typography, spacing,
  radius, shadows, motion, glow-states. Mined into `PowerCoreTheme.swift`'s
  Minimal-branch values and a new shared glow-state palette.
- `brand/brand-guidelines.md` — "precise, calm, premium, protective...
  friendly but not childish," explicit steer away from decorative/novelty
  UI fonts. This is what drove Clean Minimal away from just being a
  recolored Cosmic Meteor screen (missions/encounters/rarity badges hidden
  under Minimal, SF Rounded swapped for SF Pro) rather than a purely
  cosmetic change.
- `brand/power-core-mark.svg`, `power-core-wordmark.svg` — kept as
  reference; not wired into either app (the existing text wordmark and
  `MeteorMark` asset already cover those spots).

## What was not used

- `starter/react/`, `api/`, `schemas/`, `prompts/`, `docs/frontend-
  implementation-guide.md`, `docs/site-map.md` — all assume a from-scratch
  Next.js rebuild with a mocked backend. The web page stayed a single
  static HTML file per the existing architecture; the 5-page site
  structure in `site-map.md` was considered and explicitly declined in
  favor of enriching the existing single page.
- `docs/components.md`, `docs/content-library.json`, `docs/state-model.json`
  — component/content specs for the React rebuild. Not needed since the
  equivalent SwiftUI views and copy already exist.
