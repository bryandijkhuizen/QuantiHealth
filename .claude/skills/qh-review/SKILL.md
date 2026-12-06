---
name: qh-review
description: QuantiHealth-specific checklist on top of a normal code review — branch/version/tag hygiene, secrets, release manifests. Use alongside /code-review for changes touching release, versioning, or deploy config.
---

# QuantiHealth review checklist

Run the global `/code-review` for correctness first. Then check, when relevant:

- **Branch origin**: feature/fix work branched from `develop`, hotfixes from `main` (`docs/git-flow.md`).
- **Versioning**: no global `v<version>` tags; only `quantivita-native-ios-v*`, `progressa-native-ios-v*`, `quantivita-mcp-v*`. MCP version comes only from `services/quantivita-mcp/server/package.json`.
- **Manifests in sync**: if a target's version changed, `release/apps.json` / `release/services.json` reflect it.
  ```bash
  jq -e '.apps | all(.[]; .id and .path and .platform and .scheme and .tagPrefix and .currentVersion and .bundleIdentifier and .teamId)' release/apps.json
  jq -e '.services | all(.[]; .id and .path and .tagPrefix and .versionFile and .testCommand)' release/services.json
  ```
- **No hardcoded secrets**: deploy values come from GitHub Secrets listed in `docs/git-flow.md`, never inline.
- **Nothing staged that shouldn't be**: `node_modules/`, `Pods/`, `graphify-out/`, build output, local notes, or the nested `Progressa/progressa-landing-page/progressa-landing/` repo.
- **Workflows untouched unless intended**: `.github/workflows/testflight.yml` and `.github/workflows/deploy-quantivita-mcp.yml` are the only deploy triggers.
