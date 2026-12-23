# Quantivita Desktop

Web dashboard for Quantivita, per `docs/quantivita-desktop-vision.md`. Vite + React + TypeScript,
talking to the existing `services/quantivita-mcp/server` Express backend over its
session-cookie-authenticated `/api/me/*` endpoints.

## Develop

```bash
npm install
npm run dev
```

The dev server proxies `/api/*` to `http://localhost:8080` (see `vite.config.ts`), so run the
MCP server there too:

```bash
cd ../../services/quantivita-mcp/server
npm start
```

Sign in at `/sign-in` with the account id and sync token an already-synced Quantivita iOS
account registered with the homeserver (`POST /api/accounts/register`).

## Structure

- `src/styles/theme.css` — design tokens (light/dark, domain accent colors).
- `src/components/layout/` — sidebar navigation + page shell.
- `src/components/widgets/` — reusable widget primitives (metric, sparkline, line chart, workout summary).
- `src/pages/` — one page per sidebar domain; only Overview is wired to real data so far.
- `src/lib/api.ts` — fetch wrapper for the MCP server's `/api/me/*` endpoints.
- `src/lib/whatsNew.ts` — release notes per version for the "What's New" dialog; add an entry when
  you raise `version` in `package.json`. `?whatsNewPreview` forces the dialog on the dev server.

## Status

Phase 1 ("Foundation") per the vision doc's roadmap: navigation, design system, widget
primitives, and a real Overview page. Every other domain page is a stub pending Phase 2+.
