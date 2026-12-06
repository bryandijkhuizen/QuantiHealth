---
name: qh-feature
description: Start and ship a QuantiHealth feature branch the repo's way. Use when asked to build a new feature or capability in this monorepo.
---

# QuantiHealth feature workflow

1. Confirm target(s): `QuantivitaNative`, `ProgressaNative`, or `services/quantivita-mcp/server`. Read the matching entry in `release/apps.json` or `release/services.json`.
2. Branch from `develop`:
   ```bash
   git checkout develop && git pull origin develop
   git checkout -b feature/<short-description>
   ```
   (`scripts/git_flow_start.sh feature <short-description>` does this.)
3. Implement the smallest complete change. Reuse existing services/views/components (see `qh-frontend` for native UI, `qh-architecture` for anything crossing app boundaries).
4. Run the smallest relevant test command for the touched target (`testCommand` in the manifest, or `npm test` in `services/quantivita-mcp/server`).
5. `graphify update .` after code changes.
6. Open a PR into `develop`. Do not tag — tags happen only in the release flow (`docs/git-flow.md`).

Full process detail: `docs/ai-agent-runbook.md`, `docs/git-flow.md`.
