---
name: qh-fix
description: Fix a bug in QuantiHealth with the repo's small-fix branch flow. Use for targeted bug fixes, not new features.
---

# QuantiHealth fix workflow

1. Reproduce or confirm the bug first — find the failing test, error log, or steps, before touching code.
2. Branch from `develop`:
   ```bash
   git checkout develop && git pull origin develop
   git checkout -b fix/<short-description>
   ```
   (`scripts/git_flow_start.sh fix <short-description>` does this.)
3. Make the minimal change that fixes the root cause. No unrelated refactoring.
4. Add or update a test that would have caught the bug, where practical.
5. Run only the smallest relevant test command for the touched target (see `release/apps.json` / `release/services.json` for `testCommand`, or `npm test` in `services/quantivita-mcp/server`).
6. `graphify update .` after code changes.
7. Open a PR into `develop`.

Production-only issue? Use a `hotfix/*` branch from `main` instead — see `docs/git-flow.md`.
