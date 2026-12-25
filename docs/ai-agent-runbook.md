# AI Agent Runbook

This is the handoff guide for Codex, Claude, Copilot, and other code AI agents working in QuantiHealth.

## Repository Shape

- This directory is the QuantiHealth monorepo.
- Active TestFlight apps:
  - `QuantivitaNative`, version starts at `0.1.0`
  - `ProgressaNative`, version starts at `2.0.0`
  - `VitaplateNative`, version starts at `0.1.0`
  - `VitaskateNative`, version starts at `0.2.0`
- Active service:
  - `services/quantivita-mcp/server`, versioned independently from apps
- Flutter app archives have been removed from this repo.
- `Progressa/progressa-landing-page/progressa-landing/` is a standalone nested repo and is ignored here.

## First Checks

```bash
git branch --show-current
git status --short
cat release/apps.json
cat release/services.json
```

For codebase questions, use Graphify first:

```bash
graphify query "<question>"
```

## Branches

- `feature/<short-description>` from `develop`
- `fix/<short-description>` from `develop`
- `hotfix/<short-description>` from `main`
- `release/<target>-<version>` from `develop`

Helper:

```bash
scripts/git_flow_start.sh feature workout-polish
scripts/git_flow_start.sh fix mcp-missing-days
scripts/git_flow_start.sh release progressa-native-ios-2.0.0
scripts/git_flow_start.sh release quantivita-mcp-0.2.1
```

## Release Tags

Use `scripts/release.sh start <product> <x.y.z>` and, after the merge, `scripts/release.sh tag <product>`
for every product in `release/products.json`; `docs/git-flow.md` explains both. Change a product in
`release/products.json`, then run `scripts/release_manifest.sh` to rewrite the two older manifests.

Use only target-specific tags:

- `quantivita-native-ios-v<version>`
- `quantivita-mac-v<version>`
- `progressa-native-ios-v<version>`
- `vitaplate-native-ios-v<version>`
- `vitaskate-native-ios-v<version>`
- `quantivita-mcp-v<version>`
- `quantivita-style-guide-v<version>`
- `quantivita-desktop-v<version>`

Do not create a global `v<version>` tag.

## TestFlight

App metadata lives in `release/apps.json`.

After merging a release branch into `main`, tag the target:

```bash
git tag quantivita-native-ios-v0.1.0
git push origin main --tags
```

or:

```bash
git tag progressa-native-ios-v2.0.0
git push origin main --tags
```

These tags trigger `.github/workflows/testflight.yml`.

### Quantivita for Mac

The Mac app (`QuantivitaMac`, a target in `QuantivitaNative.xcodeproj`) goes to TestFlight for Mac
through the same workflow, with its own tag and its own version:

```bash
git tag quantivita-mac-v0.1.0
git push origin main --tags
```

- Its version is `MARKETING_VERSION` of the `QuantivitaMac` target and `currentVersion` of
  `quantivita-mac` in `release/products.json`. `scripts/release.sh start quantivita-mac <x.y.z>`
  changes it in the project and in `QuantivitaNative/Scripts/add_mac_target.rb`; it does not
  follow the iPhone app's version.
- The build number is the workflow's run number, passed on the command line.
- Once, before the first release: create the app in App Store Connect (platform macOS, bundle ID
  `com.bryandijkh.quantivita.mac`), then run the workflow by hand with app `quantivita-mac` and
  `bootstrap_signing` on. That registers the App ID with Sign in with Apple and makes the Mac
  profile and the installer certificate.
- The Mac app has no What's New sheet.
- To try a build on this Mac only: build the `QuantivitaMac` scheme in Release and copy
  `Quantivita.app` to `/Applications/Quantivita for Mac.app`. `/Applications/Quantivita.app` is the
  iPhone app from the App Store; leave it.

### What's New sheet

Every app shows a one-time "What's New" sheet the first time someone opens a new version
(TestFlight or App Store). Fresh installs skip it. When you bump an app's version, add an
entry for that exact version to `WhatsNewCatalog.releases` in:

- `QuantivitaNative/QuantivitaNative/Models/WhatsNew.swift`
- `ProgressaNative/ProgressaNative/Models/WhatsNew.swift`
- `VitaplateNative/VitaplateNative/Rules/WhatsNew.swift`
- `VitaskateNative/VitaskateKit/Sources/VitaskateKit/WhatsNew.swift`

Write the notes for users, not developers: short titles, one plain sentence each, no
technical terms. `testCurrentAppVersionHasReleaseNotes` fails when the current version has
no entry. Debug builds can force the sheet with the `-whatsNewPreview` launch argument.

Vitaplate: wrap the texts in `String(localized:)` and run `Scripts/sync_strings.sh` after a
build. Vitaskate: the texts are keys, so add each one to `en.lproj` and `nl.lproj` in
`VitaskateKit/Sources/VitaskateUI/Resources`, and give each item an SVG path as its icon.

Quantivita Desktop (`apps/quantivita-desktop`) shows the same notes as a dialog, once per
version per browser; a first visit skips it, and Settings can open it again. When you raise
`version` in its `package.json`, add an entry for that version to `WHATS_NEW` in
`src/lib/whatsNew.ts`. The dev server forces the dialog with `?whatsNewPreview`.

## MCP / Homeserver

MCP metadata lives in `release/services.json`.

Version file:

```txt
services/quantivita-mcp/server/package.json
```

Release example:

```bash
git checkout develop
git checkout -b release/quantivita-mcp-0.2.1
cd services/quantivita-mcp/server
npm version 0.2.1 --no-git-tag-version
npm test
cd ../../..
git add services/quantivita-mcp/server/package.json services/quantivita-mcp/server/package-lock.json
git commit -m "Prepare Quantivita MCP 0.2.1"
```

After merge to `main`:

```bash
git tag quantivita-mcp-v0.2.1
git push origin main --tags
```

This tag triggers `.github/workflows/deploy-quantivita-mcp.yml`.

## Local Validation

Use what matches the touched target:

```bash
cd services/quantivita-mcp/server && npm test
```

```bash
jq -e '.apps | length > 0 and all(.[]; .id and .path and .platform and .scheme and .tagPrefix and .currentVersion and .bundleIdentifier and .teamId)' release/apps.json
jq -e '.services | length > 0 and all(.[]; .id and .path and .tagPrefix and .versionFile and .testCommand)' release/services.json
```

```bash
bash -n scripts/*.sh
ruby -c fastlane/Fastfile
ruby -c fastlane/Appfile
```

After code changes:

```bash
graphify update .
```

## GitHub Setup

There may be no remote yet. Check with:

```bash
git remote -v
```

When a GitHub repo exists:

```bash
git remote add origin <git-url>
git push -u origin main
git push -u origin develop
scripts/configure_branch_protection.sh owner/repo
```

Required secrets are listed in `docs/git-flow.md`.
