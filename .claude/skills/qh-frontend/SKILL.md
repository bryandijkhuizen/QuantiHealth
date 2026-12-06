---
name: qh-frontend
description: Build or change UI in QuantiHealth — SwiftUI screens in QuantivitaNative/ProgressaNative, or the web dashboard in services/quantivita-mcp/server/public and docs/quantivita-desktop-vision.md. Use for any frontend/design work.
---

# QuantiHealth frontend work

## Native iOS (QuantivitaNative / ProgressaNative)

- Match existing SwiftUI view and service patterns already in the target (`Services/`, `Views/`, `Models/`) rather than introducing a new pattern.
- No new third-party dependencies without asking first.
- Keep HealthKit-reading code in the existing `*HealthKitService` files; don't scatter HealthKit calls into views.
- Follow Apple HIG defaults (system fonts, system colors, native controls) unless a screen already establishes a different convention — match that instead.

## Web dashboard (Quantivita Desktop / `services/quantivita-mcp/server/public`)

The product vision and full design system (navigation, domain accent colors, widget anatomy, layout philosophy) live in `docs/quantivita-desktop-vision.md` — read section 4 (Design system) before building any screen.

- Minimal, Apple-inspired: generous whitespace, rounded cards, subtle borders, muted domain accent colors, no heavy gradients or decoration.
- Reuse the existing widget/card patterns once more than one exists — don't hand-roll a new card style per page.
- Don't implement the whole product vision at once — see `qh-architecture` and section 22 of the vision doc for phased scope.

Test UI changes in a real browser/simulator before reporting done (per the top-level `CLAUDE.md` / global instructions).
