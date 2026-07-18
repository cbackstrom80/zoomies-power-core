# Web App Code

`index.html` — an on-brand marketing/landing page for Power Core. Static,
self-contained (fonts embedded as base64 `@font-face` data URIs, no
external requests), built directly from the brand system rather than
generic templates:

- Palette and component language (`NeonCard`-style edge-glow cards, energy
  meters, status pills) pulled from `../BRANDING/APP_BRAND_SYSTEM.md` and
  `../IOS-APP-CODE/PowerCoreApp/Views/Components/PowerCoreTheme.swift`.
- Typography is the brand board's actual documented pairing — Orbitron
  (display) — with Archivo standing in for DIN Next (DIN itself isn't
  freely licensable to embed; Archivo shares its engineered,
  geometric-grotesque character) — plus JetBrains Mono for telemetry-style
  stat digits.
- Copy is sourced from the real product, not invented: onboarding story
  beats (`OnboardingView.swift`), the eight Cores' actual taglines
  (`CoreProfile.swift`), the brochure's "Meet the Core" feature list and
  "Collect the Universe" line (`../BRANDING/Brochure/`), and Guardian
  Mode's existing "not yet a certified safety feature" honesty from the
  app itself — nothing here overclaims what the product actually does.

Open `index.html` directly in a browser — no build step, no dependencies.

**Not built yet:** the transactional PowerCore Store (cart, checkout,
sound-pack purchase flow) described in
`../PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md` — that needs `core-api`'s
catalog/checkout endpoints and a payment-provider decision (flagged as
genuinely open in that doc) before it's a UI problem rather than a
backend one. This page is the brand-facing front door; the store is a
separate, later build.
