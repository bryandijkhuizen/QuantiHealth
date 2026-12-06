# Quantivita Style Guide

A standalone, static design-system site documenting Quantivita's visual
identity, design tokens, components, widgets and charts — shared across iOS,
web and desktop. See it live by running `npm run dev` or the deployed
instance (see below).

## Canonical tokens

`src/tokens/tokens.json` is the single source of truth. Edit it, then run:

```bash
npm run tokens
```

This regenerates `src/tokens/tokens.css` (CSS custom properties, consumed by
every component here) and `public/tokens/tokens.swift` (a SwiftUI mapping),
alongside copies of all three served for download from the Design Tokens
page. Both `dev` and `build` run this automatically (`predev` / `prebuild`).

## Local development

```bash
npm install
npm run dev   # http://localhost:5174
```

## Deployment

Deployed the same way as `services/quantivita-mcp`: a tag matching
`quantivita-style-guide-v*.*.*` triggers
`.github/workflows/deploy-quantivita-style-guide.yml`, which builds the app
and, on the home server's self-hosted runner, runs
`scripts/release_style_guide.sh`. That script rsyncs this folder to
`~/stacks/quantivita-style-guide/` and runs
`docker compose up -d --build` there, using the `Dockerfile` in this folder
(a multi-stage build: Vite build → static `nginx:alpine`).

- Port: `8089` (host) → `80` (container) — see `docker-compose.yml`.
- No database, no auth, no environment variables: it's a fully static
  bundle, so there's nothing to configure.
- Health check: `GET /healthz`.
- Hostname: `design.quantivita.bryandijkh.com`. Like
  `api.quantivita.bryandijkh.com`, the reverse-proxy/DNS entry for this
  lives on the home server itself, outside this repo — point it at
  `127.0.0.1:8089`. Not publicly linked anywhere; keep it unlisted/internal
  unless you want it public.

### Manual deploy / redeploy

```bash
git tag quantivita-style-guide-v0.1.1
git push origin main --tags
```

Or trigger `deploy-quantivita-style-guide.yml` manually via
`workflow_dispatch` to redeploy the current `main` without a version bump.

### Updating content

Edit `src/pages/*.tsx` (one file per sidebar section) or the shared
components in `src/components/`. Sample data lives in
`src/data/sampleData.ts` — all fictional, no real health data.
