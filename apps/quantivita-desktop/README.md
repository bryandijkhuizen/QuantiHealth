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

## Deployment

Deployed like the style guide: a tag matching `quantivita-desktop-v*.*.*` triggers
`.github/workflows/deploy-quantivita-desktop.yml`, which lints and builds the app and, on the
home server's self-hosted runner, runs `scripts/release_quantivita_desktop.sh`. That script
rsyncs this folder to `~/stacks/quantivita-desktop/` and runs `docker compose up -d --build`
there, using the `Dockerfile` in this folder (Vite build → `nginx:alpine`).

- Port: `8091` (host) → `80` (container), see `docker-compose.yml`. When that port is taken on
  the home server, set `QUANTIVITA_DESKTOP_PORT` in `~/stacks/quantivita-desktop/.env`; the
  deploy script reads the same file for its checks.
- Health check: `GET /healthz`. The deploy also asks for `/api/auth/config` through the
  container, so it fails when the dashboard cannot reach the homeserver.
- API: nginx sends `/api/` and `/auth/` to the homeserver, so the browser sees one origin and
  the `qv_session` cookie works without CORS. The target is `QUANTIVITA_API_UPSTREAM`,
  by default `http://host.docker.internal:8088`: the host port of the `quantivita` stack. Set
  it in `~/stacks/quantivita-desktop/.env` when the homeserver listens somewhere else.
- Hostname: `quantivita.bryandijkh.com` (live since 0.1.0). Like `api.quantivita.bryandijkh.com`, the
  reverse-proxy/DNS entry lives on the home server itself, outside this repo: point it at
  `127.0.0.1:8091`.
- Sign-in with account id and sync token works as soon as the hostname does. "Sign in with
  Apple" comes back through `api.quantivita.bryandijkh.com`, so it also needs, in
  `~/stacks/quantivita/.env`: the dashboard's origin in `QUANTIVITA_WEB_ORIGINS`, and
  `QUANTIVITA_SESSION_COOKIE_DOMAIN=quantivita.bryandijkh.com`, which covers the dashboard
  and `api.quantivita.bryandijkh.com` alike.

### Release

See "Desktop Release Flow" in [`docs/git-flow.md`](../../docs/git-flow.md). In short: raise
`version` in `package.json`, add its notes to `WHATS_NEW`, merge to `main`, then:

```bash
git tag quantivita-desktop-v0.1.0
git push origin main --tags
```

## Status

Phase 1 ("Foundation") per the vision doc's roadmap: navigation, design system, widget
primitives, and a real Overview page. Every other domain page is a stub pending Phase 2+.
