# QuantiHealth Git Flow

This workspace uses one shared branch flow for every Quanti app and service.
Each release target has its own version number and tag prefix.

## Branches

- `main`: stable release branch. Deploys are allowed only from release tags or manual workflow dispatch.
- `develop`: integration branch for the next version.
- `feature/<short-description>`: feature work from `develop`.
- `fix/<short-description>`: small fixes from `develop`.
- `hotfix/<short-description>`: urgent production fixes from `main`.
- `release/<version>`: release preparation from `develop`.

## Versions

Use strict semantic versioning:

- `x.0.0`: major release.
- `x.y.0`: feature release.
- `x.y.z`: patch or hotfix release.

Do not use one global version for the whole workspace.

Use target-specific tags:

- Quantivita iOS: `quantivita-native-ios-v<version>`
- Quantivita for Mac: `quantivita-mac-v<version>`
- Progressa iOS: `progressa-native-ios-v<version>`
- Vitaplate iOS: `vitaplate-native-ios-v<version>`
- Vitaskate iOS: `vitaskate-native-ios-v<version>`
- Quantivita MCP / homeserver: `quantivita-mcp-v<version>`
- Quantivita Style Guide: `quantivita-style-guide-v<version>`
- Quantivita Desktop: `quantivita-desktop-v<version>`

Example:

```bash
git tag quantivita-native-ios-v0.1.0
git tag quantivita-mcp-v0.2.0
git tag quantivita-style-guide-v0.1.0
```

## Release Targets

Every product that gets released is in `release/products.json`: the apps and the services, each
with its tag prefix, its test command and, for a service, its deploy script. `release/apps.json`
and `release/services.json` are written from it by `scripts/release_manifest.sh` (CI fails when
they differ), for the workflows and fastlane lanes that still read them. Vitaride is its own
repository and is not in the list.

One script does a release of any product:

```bash
scripts/release.sh list                       # products, their version and tag
scripts/release.sh start <product> <x.y.z>    # release branch from develop, version bump, tests, PR to main
scripts/release.sh tag <product>              # after the PR is merged: tag main, which starts the deploy
```

For an app, `start` stops when the What's New file has no entry for the version, and says how to
go on. `RELEASE_DRY_RUN=1` makes the branch and commit without pushing.

`.github/workflows/release.yml` is the one release workflow: the tag says which product, the
manifest says how it is tested and deployed, and afterwards it merges `main` back into `develop`
(it leaves the pull request open when that needs a person). Products move to it one at a time.
So far: the Style guide. The others still use their own workflow, listed below, until
`release.yml` has done a real release.

App-specific release metadata lives in `release/apps.json`.
Service-specific release metadata lives in `release/services.json`.

Each app entry defines:

- app name
- app path
- platform type (`native-ios`)
- scheme
- current version
- bundle identifier
- Apple team id
- optional test command

GitHub Actions uses these manifests so every Quanti target follows the same branch rules without copy-pasted workflows.

## Feature Flow

```bash
git checkout develop
git pull origin develop
git checkout -b feature/workout-wizard

# work, test, commit
git push origin feature/workout-wizard
```

Open a PR into `develop`.

## Fix Flow

```bash
git checkout develop
git pull origin develop
git checkout -b fix/mcp-coverage-fields

# work, test, commit
git push origin fix/mcp-coverage-fields
```

Open a PR into `develop`.

## App Release Flow

```bash
git checkout develop
git pull origin develop
git checkout -b release/quantivita-native-ios-0.1.0

scripts/validate_release.sh 0.1.0

git push origin release/quantivita-native-ios-0.1.0
```

Open a PR into `main`. After merge:

```bash
git checkout main
git pull origin main
git tag quantivita-native-ios-v0.1.0
git push origin main --tags

git checkout develop
git pull origin develop
git merge --no-ff main
git push origin develop
```

## MCP / Homeserver Release Flow

The Quantivita MCP server is versioned independently from the apps.
Its version source is `services/quantivita-mcp/server/package.json`.

Use MCP-specific release branches and tags:

```bash
git checkout develop
git pull origin develop
git checkout -b release/quantivita-mcp-0.2.0

cd services/quantivita-mcp/server
npm version 0.2.0 --no-git-tag-version
npm test
cd ../../..

git add services/quantivita-mcp/server/package.json services/quantivita-mcp/server/package-lock.json
git commit -m "Prepare Quantivita MCP 0.2.0"
git push origin release/quantivita-mcp-0.2.0
```

Open a PR into `main`. After merge:

```bash
git checkout main
git pull origin main
git tag quantivita-mcp-v0.2.0
git push origin main --tags
```

The `quantivita-mcp-v*.*.*` tag triggers `.github/workflows/deploy-quantivita-mcp.yml`.

## Style Guide Release Flow

The style guide follows the same pattern as the MCP server, independently
versioned from `apps/quantivita-style-guide/package.json`:

```bash
git checkout develop && git pull origin develop
git checkout -b release/quantivita-style-guide-0.1.0
cd apps/quantivita-style-guide
npm version 0.1.0 --no-git-tag-version
npm run build
cd ../..
git add apps/quantivita-style-guide/package.json apps/quantivita-style-guide/package-lock.json
git commit -m "Prepare Quantivita Style Guide 0.1.0"
git push origin release/quantivita-style-guide-0.1.0
```

After merge into `main`, tag it — `git tag quantivita-style-guide-v0.1.0 && git
push origin main --tags` — which triggers
`.github/workflows/deploy-quantivita-style-guide.yml`. See
[`apps/quantivita-style-guide/README.md`](../apps/quantivita-style-guide/README.md)
for details.

## Desktop Release Flow

Quantivita Desktop follows the same pattern, independently versioned from
`apps/quantivita-desktop/package.json`:

```bash
git checkout develop && git pull origin develop
git checkout -b release/quantivita-desktop-0.2.0
cd apps/quantivita-desktop
npm version 0.2.0 --no-git-tag-version
# add the notes for 0.2.0 to WHATS_NEW in src/lib/whatsNew.ts
npm run lint && npm run build
cd ../..
git add apps/quantivita-desktop
git commit -m "Prepare Quantivita Desktop 0.2.0"
git push origin release/quantivita-desktop-0.2.0
```

After merge into `main`, tag it — `git tag quantivita-desktop-v0.2.0 && git push origin
main --tags` — which triggers `.github/workflows/deploy-quantivita-desktop.yml`. The
workflow refuses a tag that does not match the version in `package.json`. See
[`apps/quantivita-desktop/README.md`](../apps/quantivita-desktop/README.md) for the
hostname, the port and what the homeserver needs.

## Hotfix Flow

```bash
git checkout main
git pull origin main
git checkout -b hotfix/app-crash-on-launch

# work, test, commit
git push origin hotfix/app-crash-on-launch
```

Open a PR into `main`, tag the patch release after merge, then merge `main` back into `develop`.

## Required GitHub Secrets

Shared:

- `APP_STORE_CONNECT_KEY_ID`
- `APP_STORE_CONNECT_ISSUER_ID`
- `APP_STORE_CONNECT_API_KEY_BASE64`
- `MATCH_PASSWORD`
- `MATCH_GIT_URL`
- `MATCH_GIT_BASIC_AUTHORIZATION`
- `VITAPLATE_CONTACT_EMAIL` (Vitaplate only: contact address in the User-Agent for Open Food Facts)

MCP deploy:

- `QUANTIVITA_HOMESERVER_HOST`
- `QUANTIVITA_HOMESERVER_USER`
- `QUANTIVITA_HOMESERVER_DIR`
- `QUANTIVITA_HOMESERVER_SSH_KEY`
- `QUANTIVITA_PUBLIC_BASE_URL`
- `QUANTIVITA_SESSION_SECRET`
- `APPLE_WEB_CLIENT_ID`
- `PROGRESSA_API_BASE_URL`
- `STRAVA_CLIENT_ID`
- `STRAVA_CLIENT_SECRET`
- `STRAVA_REDIRECT_URI`
- `STRAVA_API_BASE_URL`

The deploy runs on the homeserver's own runner; the service's runtime values (also
`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY`, `QUANTIVITA_STORAGE`) are
read from `~/stacks/quantivita/.env` on that host, not from GitHub Secrets.

The Vita apps (Vitaskate, Vitaplate) sign in with Apple against this service. Which apps may do
that is `VITA_APP_BUNDLE_IDS` in the same `.env`, as `app=bundle.id` pairs separated by commas;
without it the service allows `vitaskate=com.bryandijkh.vitaskate` and
`vitaplate=com.bryandijkh.vitaplate`. Add a pair there when a new Vita app starts signing in.
Sign in with Apple is an App ID capability (`APPLE_ID_AUTH` in `release/apps.json`): the first
TestFlight run after adding it needs `bootstrap_signing=true`, so the profile is renewed.

## Branch Protection

Run `scripts/configure_branch_protection.sh owner/repo` after the GitHub repo exists and `gh auth status` passes.
