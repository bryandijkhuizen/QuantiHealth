# Progressa ↔ Quantivita integration

Status: Phases 1-9b done (inert in production). **2026-12-20: direction changed to a
hard link — one identity, one database, no connect flow. See §10; it supersedes §2.3 and
Phases 10-13.**
**2026-12-30: training moved out of Quantivita again. See §11; it supersedes the
Health/Training switcher and §2.10 on the app side. The server routes stay.**
This document is the single source of truth for this effort per `AGENTS.md`; update it
as implementation proceeds instead of re-explaining decisions in chat.

## 0. Scope (as decided by the user, 2026-12-06)

Original brief asked for a full merge that ends with retiring the standalone Progressa
app. After repository analysis surfaced a conflict with that premise (see §1), the user's
decision was:

> "Volledige merge maar nog wel naast elkaar laten bestaan (dus ook zelfde DB)" —
> full merge, but keep both apps existing side by side, sharing the same database.

Concretely:
- **In scope**: unify the Training (Progressa) and Health (Quantivita) data model onto one
  shared database/backend; migrate Quantivita's existing workout history into it; workout
  reconciliation; Strava integration on the unified model; Health/Training switcher;
  desktop/web exposure of Training data. Non-destructive only; dry run + explicit approval
  gate before any production migration.
- **Out of scope** (dropped from the original brief): retiring `ProgressaNative`. It keeps
  shipping as its own app. Its social feed, nutrition/supplements diary, StoreKit
  premium/ads, and push notifications stay inside Progressa — nothing here rebuilds them in
  Quantivita, and nothing here removes them from Progressa.

## 1. Current architecture

### Quantivita (`QuantivitaNative` + `services/quantivita-mcp/server`)

- Backend: Express app (`services/quantivita-mcp/server/src/server.js`), also an MCP
  server. **No database** — per-account state is a flat JSON file,
  `${QUANTIVITA_DATA_DIR}/<accountId>.json`, read/written wholesale via `readUserData()` /
  `writeUserData()`. Shape: `{ profile, daily[], workouts[], integrations }`.
- Auth: Sign in with Apple, ID token verified against Apple's JWKS (`jose`), own
  `accountId`, signed `qv_session` cookie. Entirely independent of Supabase.
- Workout model (JSON, per account): `{ id, source, externalWorkoutId, title, startTime,
  durationMinutes, energyKcal, distanceMeters, averageHeartRate, maxHeartRate, typeCode,
  progressaDetails?, healthActivityLink? }`. `source` is `'progressa' | 'healthkit' |
  'manual' | ...`; `progressaDetails` carries `{ exerciseCount, totalSets, totalVolumeKg,
  exercises[] }` when a workout came from Progressa.
- **Existing Progressa integration** (already built and deployed, not a stub):
  - `GET /api/users/:accountId/integrations/progressa` / `POST .../connect` /
    `POST .../exchange` / `DELETE ...` — link/unlink a Progressa (Supabase) identity to a
    Quantivita account. Tokens are stored in the account's own JSON
    (`accounts[accountId].progressa`).
  - `GET /api/me/progressa/workouts`, `GET /api/users/:accountId/integrations/progressa/workouts`
    — pulls workouts from the Progressa bridge API and normalizes them
    (`normalizeProgressaWorkout` / `normalizeProgressaSetRows` in `server.js`) into the
    Quantivita workout shape above, then merges them into the account's JSON via
    `mergeById`.
  - `GET /api/users/:accountId/integrations/progressa/progress-index` — proxies Progressa's
    `progress_index` Postgres RPC.
  - `services/quantivita-mcp/server/src/strava-sync.js` already special-cases
    `progressaDetails.exercises` to build a strength-activity description/TCX for Strava and
    dedups uploads via a `progressa:<externalWorkoutId>` tag.
  - `services/quantivita-mcp/server/src/workout-merges.js` — manual "Merge Lab" to combine
    same-sport activities (explicitly refuses to merge Progressa strength workouts: "Strength
    workouts cannot be combined here").
  - Tests: `test/progressa-flow.test.js`, `test/strava-flow.test.js`,
    `test/workout-merges*.test.js`.

### Progressa (`ProgressaNative` + `Progressa/progressa-quantivita-api`)

- `ProgressaNative` is a **Flutter → native iOS migration in progress**
  (`ProgressaNative/MIGRATION_PLAN.md`, `FEATURE_PARITY_CHECKLIST.md`), much broader than a
  strength-training app: workouts/routines/exercises/sets, HealthKit import/link, a social
  feed (posts/comments/likes/follows/profiles), food diary + supplements, measurements,
  StoreKit premium + ads, push notifications. Flutter remains the release fallback until
  parity is reached.
- Backend: **Supabase** (Postgres + Auth + RLS). The native app talks to Supabase directly
  (REST/RPC via the Supabase client, service-invoker RPCs) for its own features — RLS is the
  authorization boundary, not a Quantivita-style server-mediated API.
- `Progressa/progressa-quantivita-api` is a **small separate Node/Express service** that
  exists *only* to bridge Progressa → Quantivita: `progressa://quantivita-connect` deep
  link, one-time AES-GCM-encrypted link codes (5 min TTL, single use), `/api/quantivita/
  exchange-code`, `/api/quantivita/refresh-token`, and `GET /api/users/:userId/workouts`
  (joins `workouts` + `sets` + `exercises` + `workout_health_metadata`, using the Supabase
  **service role** key — not RLS — after verifying the caller's bearer token against
  Supabase Auth).
- Known Postgres schema (Training-relevant; **not a full dump** — see §6 limitations):
  - `workouts(id, user_id, title, created_at, source, location, start_time, end_time, ...)`
    — `start_time`/`end_time` nullable, added by `20261102_workout_sessions.sql` for live
    sequence tracking; a partial unique index enforces one active workout per account.
  - `exercises(id, user_id, is_active, name, weight_type, default_muscles, ...)` — built-in
    (`user_id is null`) and custom (owned) exercises.
  - `workout_exercise_blocks(id, workout_id, exercise_id, sort_order)` +
    `workout_exercise_block_order(workout_id, exercise_block_id, sort_order)` — a workout can
    repeat the same exercise as separate ordered blocks.
  - `sets(id, user_id, workout_id, exercise_id, weight_kg, base_weight_kg, added_weight_kg
    [generated], reps, rir, side, is_warmup, created_at)` — `base_weight_kg` /
    `added_weight_kg` (added machine/assistance load) added by `20261113_exercise_load.sql`,
    with a trigger (`snapshot_exercise_load`) that snapshots the user's current
    `exercise_load_preferences` on insert.
  - `exercise_load_preferences(user_id, exercise_id, base_weight_kg)` — per-user default
    added load per exercise (e.g. lat-pulldown bar weight).
  - `workout_health_metadata(workout_id, activity_type, health_start, health_end,
    duration_secs, calories, distance_m, avg_heart_rate, max_heart_rate)` — Progressa's own
    HealthKit-link feature (link/unlink an existing workout to Health data inside
    Progressa). **This is not the same thing as Quantivita's Health domain** — it's
    Progressa capturing a snapshot of HealthKit metrics for a workout it owns, independent of
    whether that account has ever connected to Quantivita.
  - `progress_index(p_user_id, p_from, p_to)` — a `security invoker`, `service_role`-only
    Postgres function computing an estimated-1RM progression index per exercise; granted to
    `service_role` only (called by the Node bridge, not directly by clients).
  - `workouts.source` already has at least two values in the wild: `'manual'` (default on
    `ProgressaWorkout`) and `'health_import'` (`HealthMetadataService.swift` — a HealthKit
    workout imported *inside* Progressa, title set to the HealthKit activity name). Reuse
    this column/taxonomy for Quantivita-originated rows too (e.g. add `'quantivita_manual'`,
    `'strava'`) rather than introducing a second source field.
  - `workout_health_metadata.activity_type` is **free text** (`health.activityType`, the
    HealthKit activity's display name, e.g. "Running" — not Quantivita's numeric `typeCode`).
    Resolves the open question from the first draft of this document: map Quantivita's
    `typeCode` (`activityTitleForCode()` in `services/quantivita-mcp/server/src/server.js`,
    e.g. `5 = "Strength Training"`) to/from this column **by name**, not by code — store the
    title string in `activity_type` for new rows, and derive `typeCode` by reversing
    `activityTitleForCode()` when reading. No schema change needed beyond what §2.2 already
    adds.
  - Personal records are **not a stored table** — `ProgressaStatsSummary.calculate()`
    (`ProgressaNative/ProgressaNative/Models/ProgressaModels.swift`) derives them client-side
    from `sets` rows. Keep this pattern; don't introduce a redundant PR table.
  - Routines/templates: `ProgressaRoutine` / `ProgressaRoutineExercise` /
    `ProgressaRoutineSet` (`RoutineModels.swift`) map to the live `routines`,
    `routine_exercise_entries`, `routine_set_entries` tables (confirmed against the schema
    dump — see §2.6).
  - Measurements: `ProgressaMeasurement` (`measurements` table, inferred) — out of scope
    (Training/Health only), left untouched in the shared DB.

### Identity today

Two independent identity systems, bridged per-account by the existing connect flow:
- Quantivita: `accountId` (its own), Apple-ID-verified.
- Progressa: Supabase Auth `user_id` (uuid), email/password or Sign in with Apple.
- A Quantivita account that has connected Progressa stores Progressa's
  `accessToken`/`refreshToken`/`userId` in its own JSON (`accounts[accountId].progressa`).
  An unconnected Quantivita account has **no corresponding Supabase `auth.users` row at
  all**.

## 2. Target architecture

### 2.1 Shared database: extend Progressa's existing Supabase/Postgres project

**Decision, flagged rather than assumed — recommended default, not yet executed:**
reuse Progressa's existing Supabase/Postgres project as the one shared database, instead of
provisioning a new database and migrating Progressa onto it.

Rationale: Progressa already has a mature, RLS-secured, migration-tracked relational
schema for exactly the Training domain (`workouts`, `exercises`, `sets`, blocks,
`workout_health_metadata`); Quantivita today has no real database at all (flat JSON files).
Standardizing on the schema that already exists and is actively migrated (`Database/
migrations/`) is the additive, lowest-risk choice, and matches `qh-architecture`'s
"prefer additive changes over refactors." The alternative (new DB, migrate both apps onto
it) would mean re-deriving Progressa's RLS policies and triggers from scratch for no
functional gain.

Consequence: `services/quantivita-mcp/server` gains a Postgres/Supabase data-access layer
(reusing `@supabase/supabase-js`, already a dependency of
`Progressa/progressa-quantivita-api`, so no new dependency family) alongside its current
JSON-file layer, and the Health domain (daily entries, biomarkers, Strava tokens, Quantivita
account/integration state) moves into new tables in that same Postgres project. Progressa's
own app and its existing Postgres schema are otherwise untouched — it keeps reading/writing
`workouts`/`exercises`/`sets` exactly as today.

### 2.2 Unify on `workouts` + `workout_health_metadata` as the cross-domain tables

`workouts` becomes the single canonical table for **both** domains:
- Training-originated rows (today's Progressa workouts): unchanged — `user_id`, `title`,
  `created_at`, `source`, `location`, `start_time`, `end_time`, with `exercises`/`sets` as
  today.
- Health-originated rows (Apple Health imports, manual Quantivita entries, Strava-only
  activities): new rows in the same table, with no `workout_exercise_blocks`/`sets` rows (a
  cardio/Health workout has no sets, same as Progressa's own cardio sessions already have
  none).

`workout_health_metadata` is extended (additive columns, nothing removed) to become the
single place external identifiers and Health metrics live for a workout, matching the
brief's unified-data-model request:
- Add `apple_health_workout_id text`, `strava_activity_id text`, `quantivita_account_id
  text`, `notes text`.
- Keep existing `activity_type, health_start, health_end, duration_secs, calories,
  distance_m, avg_heart_rate, max_heart_rate`.
- A workout with **no** `workout_health_metadata` row is Training-only (pure Progressa
  strength session with no Health linkage) or Health-only is impossible under this model
  (every Health-originated row gets a `workout_health_metadata` row by construction).

This reuses an existing table rather than inventing a parallel one, per "reuse existing
implementations wherever possible."

### 2.3 Identity: keep two identity systems, formalize the existing link

**Decided by the user (2026-12-06): option (a).** No shadow Supabase `auth.users` rows are
provisioned for Quantivita accounts. Linking Progressa is a prerequisite for the unified,
shared-DB workout experience:
- A Quantivita account that has linked Progressa already has a Progressa Supabase
  `user_id` (today's connect flow) — for that account, Quantivita's Health-originated
  workout rows are written with `workouts.user_id` = that Progressa `user_id`, so they live
  under the same RLS-owned row as the user's Progressa data, and Progressa's own app would
  (if it chose to) see them too.
- A Quantivita account that has **not** linked Progressa has no Supabase identity and gets
  **no** rows in the shared `workouts`/`workout_health_metadata` tables. Its workouts
  (Apple Health imports, manual entries, Strava-only activities) keep living in the existing
  per-account JSON file exactly as today — nothing breaks, it just doesn't get the unified
  model until the account links Progressa.
- Consequences to carry into later phases:
  - The production migration (Phase 13) only migrates Health-originated workouts for
    accounts that are *already* linked at migration time. Accounts that link later get
    their historical Health workouts migrated at link time (the connect flow's existing
    `POST .../integrations/progressa/connect` / `.../exchange` handlers are the natural
    place to trigger this backfill — reuse them rather than adding a separate migration
    trigger).
  - QuantivitaNative's UI (Phase 6/7) needs to handle "Training data isn't unified yet"
    for an unlinked account gracefully — e.g. the Health/Training switcher's Training side
    can prompt linking rather than assuming every account already has it. Concrete UX is
    deferred to Phase 7; flagging the requirement here so it isn't missed.
  - No account-creation-time behavior changes; `quantivita_accounts` (§2.7) still gets a row
    for every account regardless of link state, with `progressa_user_id` nullable as already
    drafted.

### 2.4 Health/Training switcher — done (Phases 6/7)

Implemented as a single pass, since Phase 6 (design-system alignment for the new Training
screens) has nothing to act on until Phase 7 creates those screens — the original checklist
listed them in the other order, but they were necessarily done together.

What shipped, in `QuantivitaNative/QuantivitaNative/`:
- `DesignSystem/QHTheme.swift`: added `case training` to `QHDomain` (color `#B9542E`, icon
  `dumbbell.fill`) — a sibling case rather than a parallel type, so `QHMetricCard`,
  `QHWorkoutCard`, `QHSectionHeader`, etc. work for Training screens unchanged. Also added
  `enum AppEnvironment: String { case health, training }`.
- `DesignSystem/QHComponents.swift`: added `QHEnvironmentSwitcher`, a persistent pill
  control (`Binding<AppEnvironment>`-driven, using `QHDomain.heart`/`QHDomain.training`
  colors/icons) rather than a buried Settings toggle.
- `Views/RootView.swift`: `RootView` now holds `@AppStorage("appEnvironment")
  private var appEnvironment: AppEnvironment = .health` (mirrors the existing `accentColor`
  pattern, so it survives relaunch) and renders a new private `DashboardContainer` for the
  `.dashboard` stage, which switches between `MainTabView()` and `TrainingTabView()` and
  pins `QHEnvironmentSwitcher` above both via `.safeAreaInset(edge: .top)`.
  `StrengthIndexView` lost its `private` so `TrainingTabView` can reuse it as-is.
- `Views/TrainingViews.swift` (new): `TrainingTabView` (Today, Log, Progress Index
  [reuses `StrengthIndexView`], You [reuses `SettingsView`]), `TrainingTodayView` (weekly
  workout count + latest-workout volume via `QHStatGrid`/`QHMetricCard`, latest workout via
  `QHWorkoutCard`), `TrainingLogView` (same list/card pattern as `WorkoutsView`, filtered to
  `workout.progressaDetails != nil || workout.isProgressa`), and a private
  `ProgressaLinkPrompt` (reuses `model.connectProgressa()`) shown in both screens whenever
  `model.progressaConnected` is false — per the identity decision (§0/§2.3, option (a)), the
  unified Training experience requires linking first, so there is no shadow data to show
  before that.

Verified with `xcodebuild -scheme QuantivitaNative -destination 'generic/platform=iOS
Simulator' build` (BUILD SUCCEEDED); not run in the simulator UI.

### 2.5 Desktop/web exposure

The Quantivita Desktop frontend (`apps/quantivita-desktop`, phases 1-3 already shipped by
sibling sessions — see `docs/quantivita-desktop-vision.md`) already follows a
"backend-aggregates, frontend-derives" pattern against `services/quantivita-mcp/server`.
Once Training data lives in the shared Postgres and is exposed through that same server
(new endpoints alongside the existing `/api/me/*` ones, not a separate backend — satisfying
item 8 of the brief), the desktop app consumes it the same way it consumes Health data
today. No new frontend architecture needed.

### 2.6 Routines/templates schema (resolved — no longer an open item)

From `ProgressaNative/ProgressaNative/Models/RoutineModels.swift`, confirmed against the live
schema dump (see §6):
- `routines(id, user_id, name, created_at)`.
- `routine_exercise_entries(id, routine_id, exercise_id, sort_order, user_id)` — one row per
  exercise slot in a routine. (Live table name; the Swift-model-inferred guess
  `routine_exercises` in an earlier draft of this doc was wrong — corrected now that the
  dump is available.)
- `routine_set_entries(id, routine_exercise_entry_id, routine_id, exercise_id, reps,
  weight_kg, rir, side, sort_order, user_id)` — set *templates* (planned reps/weight/RIR/
  side), not completed sets; mirrors the `workout_exercise_blocks`/`sets` shape so "start
  workout from routine" (`ProgressaRoutineDetail.workoutExercises(copyWeights:)`) is a
  straight copy into a new workout's blocks/sets. (Live name; corrected from the earlier
  guess `routine_sets`.) No change needed for the merge — this stays exactly as-is in the
  shared DB; it's Training-only data Quantivita doesn't touch.

### 2.7 New tables (Phase 3 — written and locally tested, see §6)

Confirmed against the live schema dump: none of the names below collide with an existing
Progressa table. Implemented in
`ProgressaNative/Database/migrations/20261207_quantivita_shared_db.sql`, applied and
exercised against a disposable local Postgres 16 cluster with
`ProgressaNative/Database/tests/quantivita_shared_db.sql` — **not yet applied to the live
Progressa Supabase project**, per the approval gate in §4.

- `health_daily_entries(quantivita_account_id text references quantivita_accounts(id),
  date, steps, active_energy_kcal, basal_energy_kcal, dietary_energy_kcal,
  resting_heart_bpm, max_heart_bpm, hrv_ms, respiratory_rate, oxygen_saturation, vo2_max,
  body_mass_kg, sleep_minutes, wrist_temperature_c, body_temperature_c, created_at,
  updated_at, primary key (quantivita_account_id, date))` — one row per account per day,
  replacing the `daily[]` array in today's JSON file. Field names taken directly from the
  existing `server.js` daily-entry fields. RLS enabled, no `authenticated`/`anon` policy
  granted — this table is written only by the Quantivita backend's service-role key.
- `quantivita_accounts(id text primary key, progressa_user_id uuid references
  auth.users(id) on delete set null, created_at)` — replaces today's `accounts[accountId]`
  JSON entry. `id` is the account id already in use (`qv_<sha256 of the Apple subject,
  truncated>`, from `accountIdForAppleSubject()` in `server.js`) — not a new identifier, and
  there's no separate `apple_user_id` column: the raw Apple subject is one-way-hashed into
  `id` and isn't stored anywhere today, so adding it back would be a new capability, not a
  mirror of the existing system. `progressa_user_id` stays nullable per §2.3's decision
  (option (a)) — Training/shared-DB features check this column and fall back to the legacy
  JSON path when it's null.
- `quantivita_integrations(quantivita_account_id text references quantivita_accounts(id),
  provider, access_token_encrypted, refresh_token_encrypted, expires_at, metadata jsonb,
  created_at, updated_at, primary key (quantivita_account_id, provider))` — replaces today's
  per-account `strava`/`progressa` JSON blocks (both already store tokens via app-level
  `encryptSecret()`/AES-GCM today; **keep encrypting at the application layer when moving
  to Postgres** — don't rely on `pgcrypto` alone or store tokens in plaintext columns, to
  preserve the current security posture). One row per `(account, provider)` pair instead of
  a fixed `strava`/`progressa` key per account, so adding a future provider doesn't need a
  schema change.
- `workouts` gets five new nullable columns: `apple_health_workout_id uuid` (unique
  partial index), `strava_activity_id text` (unique partial index — stored as text, matching
  `String(activity_id)` already used in `strava-sync.js`, not `bigint`), `quantivita_account_id
  text` (indexed), `quantivita_workout_id text` (unique partial index on
  `(quantivita_account_id, quantivita_workout_id)` — added once Phase 4 needed a migration
  idempotency key that actually exists in today's JSON; see §4 item 3), `notes text`. No
  existing column or constraint on `workouts` changes; `source` already has no `CHECK`
  constraint restricting its values, so new Health/Strava-originated values need no migration.

### 2.8 Quantivita-side Postgres data-access-layer — done (Phase 5)

Implemented as `services/quantivita-mcp/server/src/shared-db.js`, sitting *alongside* the
existing `readUserData`/`writeUserData` JSON-file functions, not replacing them (that
replacement is a later, separately-approved cleanup, per §4 item 6's rollback philosophy).
Uses `@supabase/supabase-js` (added as a direct dependency of this package — already used
the same way by `Progressa/progressa-quantivita-api`, so not a new dependency *family*) and
the same **service-role** client pattern established there, rather than a second,
RLS-based authorization model.

Two refinements made while implementing the sketch, both because the interface as drafted
didn't quite fit what's actually in the codebase:

- **`isProgressaLinked` takes `progressaUserId`, not `accountId`.** The sketch said it
  "reads `quantivita_accounts.progressa_user_id`," but that Postgres table has zero rows
  today — it's only populated by `backfillOnLink`, which only runs once an account links.
  The actual source of truth for "is this account linked" is still the existing JSON
  `accounts.json` registry (`accounts[accountId]?.progressa?.userId`), which server.js
  already has in hand at every call site. So `isProgressaLinked`/`readSharedWorkouts`/
  `writeHealthOriginatedWorkout` take the already-resolved `progressaUserId` (or `null`)
  as a parameter instead of re-deriving it from `accountId` — simpler, more testable, no
  behavior difference for callers.
- **`normalizeProgressaWorkout`/`normalizeProgressaSetRows` were extracted, not just
  imported.** They were private, unexported functions inside `server.js`; importing them
  into `shared-db.js` as-is while `server.js` also imports from `shared-db.js` (for
  `backfillOnLink`) would create a circular import. Moved them, and their small
  dependencies (`setLoad`, `groupSets`, `normalizeHealthActivityLink`,
  `totalVolumeForExercises`, `exercisesHaveVolumeData`, `progressaWorkoutTitle`,
  `objectValue`), to a new `services/quantivita-mcp/server/src/progressa-normalize.js`
  that both files import from. Pure extraction, no behavior change — the full test suite
  (unaffected tests included) was re-run after the move to confirm.

What's implemented, matching the sketch otherwise:

- `readSharedWorkouts(progressaUserId, { from, to, limit, workoutId, linkedOnly })` → `null`
  if not linked. Otherwise queries `workouts`, `workout_health_metadata` and `sets`
  (joined with `exercises`/`workouts`) with the **exact same `.select()` column lists** as
  `Progressa/progressa-quantivita-api/src/server.js`'s `/api/users/:userId/workouts` route,
  assembles the same `rows` + `workoutsWithoutSets` shape that route builds, and feeds it
  through `normalizeProgressaWorkouts` — so this direct-Postgres path produces byte-
  identical output to the existing HTTP-bridge path for the same data. Defaults
  `linkedOnly` to `true`, matching how `server.js`'s existing `sendProgressaWorkouts` calls
  the bridge today.
- `writeHealthOriginatedWorkout(accountId, progressaUserId, workout)` → `null` if not
  linked. Otherwise upserts into `workouts` (`source: 'quantivita'`) +
  `workout_health_metadata` (skipped if the workout has no `startTime`, since that table's
  columns are `NOT NULL`), idempotent on `(quantivita_account_id, quantivita_workout_id)` —
  looked up explicitly (select, then insert-or-update) rather than via
  `upsert(onConflict: ...)`, because that pair is backed by a **partial** unique index (see
  §2.7); a plain `ON CONFLICT` target needs a non-partial index unless the conflict clause
  repeats the partial predicate, which `supabase-js`'s `upsert()` builder doesn't expose.
- `backfillOnLink(accountId, progressaUserId, jsonWorkouts)` → wired into
  `saveProgressaConnection` in `server.js` (the function both the `connect` and `exchange`
  routes call into), run **best-effort** right after the existing JSON-side link write:
  wrapped in try/catch, logged on failure, **never blocks or fails the link itself**. Skips
  the same workouts the Phase 4 dry-run script skips (`shouldSkipWorkout`: already-native
  Progressa rows, merge-flagged/duplicate-sourced rows) and never deletes anything from the
  JSON file.
- `isSharedDbConfigured()` gates everything: `false` until `SUPABASE_URL` /
  `SUPABASE_SERVICE_ROLE_KEY` are deliberately set for this service (they are not today —
  see below), so every function above is a safe no-op in production right now, independent
  of whether Phase 3's migration has been applied to the live project.
- Error handling/timeouts: `withTimeout`/`safeError`/`isAuthUpstreamError`, copied
  verbatim from `Progressa/progressa-quantivita-api/src/server.js` rather than inventing a
  second error-shape convention.

Tested with a fake Supabase-js query-builder client (records every chained call, resolves
through a test-supplied responder) in
`services/quantivita-mcp/server/test/shared-db.test.js` — 14 cases covering the gating
behavior, the read-path assembly (including the no-sets/synthesized-row case and a wrapped
auth-error case), the insert-vs-update idempotency, the metadata-skip-without-a-start-time
case, and the skip rules. No live or even disposable-local Postgres involved here (unlike
Phase 3/4's tests) — `@supabase/supabase-js` talks to PostgREST over HTTP, not a Postgres
connection string, so a real end-to-end check needs a real or staging Supabase project;
that's Phase 10. `npm test` (38 cases total, up from 24) all pass.

**Still not wired to run for real**: `SUPABASE_URL`/`SUPABASE_SERVICE_ROLE_KEY` aren't set
for `services/quantivita-mcp/server` in `release/services.json` or GitHub Secrets, and
Phase 3's migration hasn't been applied to the live Progressa Supabase project. Until both
of those deliberately happen, `isSharedDbConfigured()` is `false` and this is inert code.
Whether the service-role key is shared between `Progressa/progressa-quantivita-api` and
this service, or each gets its own, is still an open operational/secrets-management
question for whoever sets that up (`docs/git-flow.md`).

### 2.9 Strava integration on the unified model — done (Phase 9)

§2.7 added `quantivita_integrations(quantivita_account_id, provider, access_token_encrypted,
refresh_token_encrypted, expires_at, metadata jsonb, ...)` specifically to replace the
per-account `strava`/`progressa` JSON token blocks `server.js` already writes. This phase
wires Strava's half of that up, additively — the JSON path stays authoritative, exactly
the Phase 5 posture.

Added to `shared-db.js`: `buildIntegrationUpsertRow`/`writeIntegrationTokens(WithClient)`/
`deleteIntegrationTokens(WithClient)`. Unlike `workouts`' idempotency key (a *partial*
unique index, needing the explicit select-then-insert-or-update dance in Phase 5),
`(quantivita_account_id, provider)` is `quantivita_integrations`' real composite primary
key, so a plain `upsert(onConflict: 'quantivita_account_id,provider')` works directly.
`expires_at` is stored `timestamptz`; the JSON side stores `expiresAt` as Unix epoch
seconds, converted here.

Wired into the existing `POST .../integrations/strava/exchange` and
`DELETE .../integrations/strava` handlers in `server.js`, best-effort, same pattern as
Phase 5's `backfillOnLink` call in `saveProgressaConnection`: wrapped in try/catch, logged
on failure, never blocks the real (JSON) connect/disconnect. Gated by both
`isSharedDbConfigured()` and `isProgressaLinked(progressaUserId)` — an unlinked account's
Strava connection never touches Postgres, consistent with §2.3's identity decision.

Same "additive, inert until wired" posture as the rest of this integration:
`isSharedDbConfigured()` is false until this service has its own Supabase credentials,
which hasn't happened. `test/shared-db.test.js` gained 3 cases for the new functions; full
suite 47/47.

### 2.10 Training tab write parity — done (Phase 9b), removed from the app (§11)

User feedback after testing the Phase 6/7 switcher in TestFlight: the Training tab only
showed read-only workout *history*, and asked for real parity — logging workouts and
creating exercises from Quantivita, writing to the **same** Progressa database Progressa
itself uses, not a synced/mirrored copy. This phase adds that write path, on top of §2.8's
read path, through the identical shared-DB connection (never a Quantivita→Progressa HTTP
proxy).

**`shared-db.js`** gained a set of functions that write directly to Progressa's
pre-existing, live `workouts`/`workout_exercise_blocks`/`workout_exercise_block_order`/
`sets`/`exercises` tables, scoped by `user_id = progressaUserId` — unlike every earlier
phase, these rows ARE Progressa's own data, not a Quantivita-originated mirror, so there is
no `quantivita_account_id`/`quantivita_workout_id` lookup step. Column-for-column parity
with `ProgressaNative/Services/ProgressaClient.swift`'s own Supabase REST calls
(`createWorkout`, `fetchExercises`, `createCustomExercise`, `addExercise`, `addSet`,
`updateSet`, `deleteSet`, `deleteWorkout`): `createProgressaWorkout`,
`deleteProgressaWorkout`, `searchProgressaExercises`, `createProgressaCustomExercise`,
`addProgressaExercise` (inserts `workout_exercise_blocks` + `workout_exercise_block_order`,
then loops sets, rolling the block back if any set write fails — mirrors
`ProgressaClient.addExercise` exactly), `addProgressaSet`, `updateProgressaSet`,
`deleteProgressaSet`. Service-role key bypasses RLS here as everywhere else in this file, so
`workout_exercise_blocks`/`sets` writes explicitly verify the parent workout's
`user_id = progressaUserId` first (`assertProgressaWorkoutOwnership`) — what Postgres RLS
would otherwise enforce for a native Progressa client. `test/shared-db.test.js` gained 13
cases (ownership rejection, block-insert-then-sets-in-order, and the rollback-on-set-failure
path); full suite 60/60 (counted per-file; `npm test` aggregate differs, 0 failures either
way).

**`server.js`** exposes these under a new `/api/users/:accountId/training/*` route group —
deliberately separate from `/integrations/progressa/*` (which proxies to Progressa's own
HTTP API) so it's visible in the routing table itself that these routes are a direct DB
connection. Every route 503s with a clear message if `isSharedDbConfigured()` is false, or
409s if the account isn't linked to Progressa, before touching `shared-db.js`. `GET
.../training/workouts` also switches the *read* side for this tab from the
`fetchProgressaWorkouts` HTTP-proxy path to `readSharedWorkouts` (wired here for the first
time — it existed since Phase 5 but nothing called it over HTTP yet), for the same reason:
a genuine DB read, not a proxied one.

**QuantivitaNative** gained `TrainingWorkoutEditor` (`Views/TrainingViews.swift`) — "Log
workout" button on both Training screens → title → `createTrainingWorkout` → add exercises
via a search-first `TrainingExercisePicker` (built-in exercises plus the user's own custom
ones, with "Create ‹name›" when nothing matches, same as Progressa's own picker) → inline
per-set rows (`TrainingSetRow`: weight/reps/RIR fields, a warmup toggle, a commit button)
that call `addTrainingSet`/`updateTrainingSet`/`deleteTrainingSet` directly, without
resyncing the whole workout list on every keystroke — the editor holds its own optimistic
set list while open and calls `syncProgressa()` once when it closes, so the main list and
`WorkoutDetailView` pick up the finished workout through the existing read path. New models
(`TrainingWorkout`, `TrainingExerciseOption`, `TrainingExerciseBlock`, `TrainingSetRecord`,
`TrainingSetInput` — the last mirrors `ProgressaSetInput.isValidForEntry`'s validation rule
exactly) live in `Models/HealthModels.swift`; new `APIClient` methods and `AppModel`
wrappers follow the existing `connectProgressa`/`loadProgressa` pattern. This is new
SwiftUI built on the QH design system, not a reuse of `ProgressaNative`'s own views — the
two apps are separate Xcode targets. `xcodebuild build` succeeds;
`QuantivitaNativeTests/WorkoutDecodingTests` gained 4 cases decoding the new response
shapes and validating `TrainingSetInput.isValidForEntry`; 17/17 pass.

**Deliberately out of scope for this phase** (see §6):
- Routine/template creation or use from Quantivita (`RoutineModels.swift`/
  `RoutineService.swift` on the Progressa side) — reading/logging workouts and exercises
  only.
- Editing a workout's title/time, reordering or deleting an exercise block once added, and
  the debounce-autosave-with-manual-confirm UX `InlineSetRow` uses in `ProgressaNative` —
  `TrainingSetRow` uses an explicit commit button instead.
- Still unresolved, same as §2.8/§2.9: `SUPABASE_URL`/`SUPABASE_SERVICE_ROLE_KEY` are not
  configured for `services/quantivita-mcp/server` in production, so every function in this
  section is inert there today — **provisioning those is a deliberate operational decision
  for the user to make, not something implemented here.**

## 3. Data mapping (Training domain only — food/social/supplements/premium stay Progressa-only, untouched)

| Quantivita JSON workout field (today) | Shared-DB target |
| --- | --- |
| `id` (`progressa:<externalWorkoutId>` or synthetic) | `workouts.id` directly (drop the `progressa:` prefix wrapping — the row *is* the workout now, no copy) |
| `source` | `workouts.source` (already a column per the connect-era mapping; confirm/extend its allowed values to include `'healthkit'`, `'manual'`, `'strava'`) |
| `externalWorkoutId` | becomes redundant for Progressa-sourced rows (== `workouts.id`); kept in `workout_health_metadata` for Health-sourced rows that reference an Apple Health / Strava id |
| `title` | `workouts.title` |
| `startTime` / `endTime` | `workouts.start_time` / `workouts.end_time` |
| `durationMinutes`, `energyKcal`, `distanceMeters`, `averageHeartRate`, `maxHeartRate` | `workout_health_metadata.duration_secs` (convert), `.calories`, `.distance_m`, `.avg_heart_rate`, `.max_heart_rate` |
| `typeCode` | `workout_health_metadata.activity_type` (free text) — convert via `activityTitleForCode()` (and its reverse) in `server.js`; no schema change needed |
| `progressaDetails.exercises[].sets[]` | already native: `workout_exercise_blocks` + `sets`, no mapping needed — these rows already live in Postgres; Quantivita stops caching a flattened copy |
| `healthActivityLink` | `workout_health_metadata` row for that `workout_id` (already the same table) |
| Quantivita `daily[]` (Apple Health daily aggregates, sleep, biomarkers) | **new table**, not `workouts` — `health_daily_entries`, proposed shape in §2.7 |
| `integrations` (Strava tokens, Progressa link tokens) | new `quantivita_accounts` / `quantivita_integrations` tables, proposed shape in §2.7 |

## 4. Migration strategy

1. **Back up both stores first**: `pg_dump` the Progressa Supabase project (schema +
   data) before any DDL; snapshot every `${QUANTIVITA_DATA_DIR}/*.json` file. Neither store
   is modified before both backups exist and are verified restorable.
2. **Schema extension** (additive only) — **done, see §2.7/§6**: the new/extended columns
   on `workouts`, new `health_daily_entries` / `quantivita_accounts` /
   `quantivita_integrations` tables, as a tracked migration under
   `ProgressaNative/Database/migrations/` (the existing migration mechanism — reused, not
   replaced). Not yet applied to the live project.
3. **Dry-run migration script — done**:
   `services/quantivita-mcp/server/scripts/dry-run-shared-db-migration.js`. Reads every
   `${QUANTIVITA_DATA_DIR}/<accountId>.json` plus the `accounts.json` registry; makes **no
   database connection and writes nothing** — pure read-and-report. For each account:
   - Skipped entirely (no migration planned) if not linked to Progressa (`accounts.json`'s
     `progressa.userId`), per §2.3's decision — reported with `skippedReason`.
   - Per workout: `source === 'progressa'` rows are skipped as already-native (counted in
     `workoutsSkippedNativeProgressa`); `merge`/`duplicateSources.length > 1` rows are
     flagged for the existing Merge Lab rather than auto-migrated (`workoutsFlaggedForMergeLab`,
     per §5); a repeated workout `id` within one account's JSON (a data-quality anomaly, not
     expected) has its first occurrence migrate normally and later occurrences rejected and
     listed in `duplicateWorkoutIds`; everything else becomes a planned `workouts` +
     `workout_health_metadata` insert.
   - Idempotency key: `(quantivita_account_id, quantivita_workout_id)` — the one identifier
     every Health-originated workout already has today (today's JSON `workout.id`). This is
     why Phase 3's migration gained a `quantivita_workout_id` column (with a matching unique
     partial index) beyond what §2.7 originally drafted: nothing in the current JSON shape
     stamps a HealthKit UUID or Strava activity id onto a workout object the way
     `apple_health_workout_id`/`strava_activity_id` would need, so those two stay for
     Phase 5's write path to populate going forward, while the dry-run/migration script
     keys on the identifier that actually exists today.
   - Every daily entry for a linked account becomes a planned `health_daily_entries` upsert
     (daily health data is never Progressa-sourced, so there's no "native" skip case for it).
   - Verified idempotent and read-only by test (`test/dry-run-shared-db-migration.test.js`,
     `npm test` in `services/quantivita-mcp/server` — all 24 tests pass): re-running on
     unchanged input yields byte-identical output (minus the timestamp), and no file in the
     data directory is created, modified, or removed.
4. **Validation on the dry run**: the script's `summary` block *is* the validation report
   (counts per category above). What it does **not** do, because that needs a live
   connection it deliberately doesn't make: compare against rows that already exist in
   Postgres (e.g. to confirm a Health-sourced workout once cached under a `progressa:<id>`
   tag correctly maps back to that existing row rather than being planned as a new one).
   That comparison is a Phase 11 concern, run against a real (non-production) copy of the
   database, not added to this script to keep it provably side-effect-free.
5. **Explicit user approval required** before the dry run's plan is ever executed for real
   — per the brief and the hard constraint already acknowledged. No destructive step (schema
   drop, deleting `${QUANTIVITA_DATA_DIR}`, altering `auth.users`) runs without it, and the
   JSON files remain the fallback/rollback path until the user confirms the Postgres-backed
   path is verified in production.
6. **Rollback**: since nothing is deleted until explicitly approved later, rollback for the
   migration itself is "stop using the new tables, keep reading the JSON files" — no schema
   rollback needed for an additive migration; a later cleanup migration (dropping the
   now-unused JSON-only code path) is its own separate, explicitly-approved step.

## 5. Workout reconciliation — done (Phase 8)

Already mostly solved by the existing integration's identifier-based matching
(`externalWorkoutId`, `progressa:<id>` tagging in Strava sync) — extended rather than
replaced, per the original plan:
- Prefer matching on external ids (`apple_health_workout_id`, `strava_activity_id`, the
  new `workouts` columns from §2.7) before any timestamp heuristic.
- Fall back to the existing time-overlap heuristic (`startTime`/`endTime`/duration) only
  when no identifier match exists.
- Uncertain matches are never silently merged — left unattached (same posture as "no
  match" already had) rather than building a new manual-reconciliation UI from scratch.

What shipped: the matching logic that used to live as a private, untested
`attachProgressaToHealthWorkouts` function in `server.js` was extracted into a new
`services/quantivita-mcp/server/src/progressa-reconcile.js` (same reason
`progressa-normalize.js` was extracted in Phase 5: a standalone, unit-testable module,
`server.js` now imports it rather than defining it privately).

- **Identifier match, tried first.** Quantivita's own HealthKit-sourced workouts use the
  HKWorkout UUID as their `id` (`HealthKitService.swift:423`), so an incoming Progressa
  workout's `apple_health_workout_id` is matched against `workout.id` directly; a Strava
  activity id (`stravaActivityId`) is matched against `workout.externalWorkoutId`
  (strava-sync.js's existing convention for a non-HealthKit identifier). A match only counts
  if it's unique — more than one candidate sharing an id is treated as no match.
- **Time-overlap heuristic, fallback only.** Unchanged from the original
  `attachProgressaToHealthWorkouts` (5-second start-time window, `startDelta + endDelta`
  scoring) except it now only runs when no identifier is present, and a near-tied result
  between the best two candidates (within 1 second of each other's score) is left unmatched
  instead of silently taking the closest one.
- **Writing the identifiers.** `shared-db.js`'s `buildWorkoutUpsertRow` (Phase 5's writer)
  now populates `apple_health_workout_id` when `workout.id` is UUID-shaped, and
  `strava_activity_id` when `workout.externalWorkoutId` is purely numeric — previously
  neither of the two columns Phase 3 added for exactly this purpose was ever written.
  `readSharedWorkoutsWithClient`'s two `workouts` selects now include both columns, and
  `progressa-normalize.js` surfaces them on the normalized workout as `appleHealthWorkoutId`
  / `stravaActivityId`.

Same "additive, inert until wired" posture as the rest of this integration: the identifier
match is only ever reachable in practice once either (a) Progressa's own HTTP bridge
(`Progressa/progressa-quantivita-api`) starts selecting/returning these two new columns in
its `GET /api/users/:userId/workouts` response (not changed by this phase — that's Progressa's
own codebase), or (b) the shared-DB direct-read path (`shared-db.js`) is wired into
`sendProgressaWorkouts` in place of the HTTP bridge, which hasn't happened yet either. Until
then this extends the exact same code path with a no-op-until-populated identifier field,
and the pre-existing time-overlap behavior is unchanged for every case that doesn't involve
those new columns. `test/progressa-reconcile.test.js` (5 cases) and an added case in
`test/shared-db.test.js` cover it; full suite 44/44.

One thing left unaddressed, deliberately out of this phase's scope: a Progressa workout that
matches neither an identifier nor the time heuristic (or matches ambiguously) is still
dropped from the persisted `data.workouts` cache rather than surfaced as its own entry for
manual reconciliation — that's pre-existing `attachProgressaToHealthWorkouts` behavior, not
a regression introduced here, and changing it is a product decision beyond "extend the
matching, don't replace it."

## 6. Known limitations / open items

- ~~No full Postgres schema dump in this repo~~ — **resolved 2026-12-07.** A
  `pg_dump --schema-only --schema=public --no-owner --no-privileges` of the live Progressa
  Supabase project (self-hosted, `supabase-db`/`supabase/postgres:15.8.1.085` on the home
  server) was obtained read-only via SSH + `docker exec` and used to confirm every column
  name/type referenced in §1-§3 and to write Phase 3's migration against the real schema
  rather than Swift-model inference. The dump itself is a local scratch file, not checked
  into the repo (it also contains Progressa's full social/food/supplements schema, out of
  scope for this document). Two corrections the dump surfaced: the routines child tables
  are actually named `routine_exercise_entries`/`routine_set_entries` (§2.6, not
  `routine_exercises`/`routine_sets` as an earlier draft guessed), and `workouts`/`sets`
  have legacy, apparently-superseded sibling tables (`workout_exercises`,
  `workout_exercise_order`, `workout_sets`) still present in the live schema — left
  untouched, out of scope for this merge.
- §2.7's new tables and the `workouts` column additions are now written as a real migration
  (`ProgressaNative/Database/migrations/20261207_quantivita_shared_db.sql`) and exercised
  against a disposable local Postgres 16 cluster via
  `ProgressaNative/Database/tests/quantivita_shared_db.sql` (insert/link/cascade/unique-
  constraint checks all pass). Confirmed no naming collision against the live schema.
  **Not yet applied to the live Progressa Supabase project** — that is Phase 13's
  production-migration step, gated on the dry-run script (Phase 4, not yet written) and
  explicit user approval, per §4.
- Training tab write parity (§2.10) deliberately excludes routines/templates, editing an
  already-added exercise block's title/time/order, and deleting an exercise block once
  added — logging new workouts/exercises/sets and creating custom exercises only.
- `/api/users/:accountId/training/*` (§2.10) and §2.8's shared-DB read/write path remain
  **inert in production** until `SUPABASE_URL`/`SUPABASE_SERVICE_ROLE_KEY` are deliberately
  configured for `services/quantivita-mcp/server` and Phase 3's migration is applied to the
  live Progressa database — see Phase 5/10's checklist notes. That provisioning decision has
  not been made yet and is the user's to make.

## 7. Implementation checklist

Phased per `qh-architecture` (no phase N+1 before phase N is reviewed):

- [x] Phase 1 — repository/architecture analysis (this document, §1).
- [x] Phase 2 — target architecture + high-level schema mapping (this document, §2-§3).
- [x] Phase 2b — live schema dump obtained; identity model decided (§2.3, option (a)).
- [x] Phase 3 — database schema extension migration, written and locally tested (§2.7,
      §6) — **not yet applied to the live Progressa Supabase project.**
- [x] Phase 4 — dry-run migration script, done (§4 item 3) — **no real migration run yet.**
      Full validation report generation against a live/non-production DB copy is Phase 11.
- [x] Phase 5 — Postgres data-access layer (`shared-db.js`) implemented and unit-tested,
      wired into the connect/exchange flow as a best-effort backfill (§2.8) — **inert in
      production** until `SUPABASE_URL`/`SUPABASE_SERVICE_ROLE_KEY` are configured for this
      service and Phase 3's migration is live.
- [x] Phase 6 — UI migration / design-system alignment for the newly-surfaced Training
      screens in QuantivitaNative. Done together with Phase 7 (§2.4) — necessarily so,
      since Phase 6 has nothing to act on until Phase 7 creates the Training screens.
- [x] Phase 7 — Health/Training environment switcher. Implemented, see §2.4.
- [x] Phase 8 — workout reconciliation extension (identifier-first, per §5). Done, see §5.
- [x] Phase 9 — Strava integration extension for the unified model. Done, see §2.9.
- [x] Phase 9b — Training tab write parity: logging workouts, adding exercises/sets and
      creating custom exercises from Quantivita, writing directly to Progressa's shared
      tables. Done, see §2.10. **Inert in production**, same gating as Phase 5/9.
- Phases 10-13 below are **superseded by §10** (hard link). Kept for history.
- [ ] Phase 10 — testing (migration + rollback, idempotency, referential integrity,
      reconciliation, regression).
- [ ] Phase 11 — migration validation report generation.
- [ ] Phase 12 — deployment preparation.
- [ ] Phase 13 — production migration, **after explicit user approval of a passing dry
      run**.
- ~~Phase 14 — retire standalone Progressa app~~ — **dropped from scope**, see §0.

## 8. Migration execution instructions

**Dry run (safe — read-only, no DB connection, writes nothing):**

```
node services/quantivita-mcp/server/scripts/dry-run-shared-db-migration.js \
  --data-dir "$QUANTIVITA_DATA_DIR" --out /tmp/migration-plan.json
```

(or `--data-dir` omitted to use the `QUANTIVITA_DATA_DIR` env var; omit `--out` to print to
stdout.) Review the `summary` block and the per-account `skippedReason`/`duplicateWorkoutIds`
fields before anything further happens.

**Real migration run: not applicable yet.** No script writes to Postgres yet (that's part
of Phase 13), and per the standing hard constraint it will not be written or run without a
passing dry run on a real copy of the data plus explicit user approval.

## 9. Validation and rollback procedures

Not applicable yet beyond the high-level plan in §4 — exact validation queries/report
format will be documented here once Phase 4's dry-run script exists.

## 10. Hard link: one identity, one database, no connect flow (planned 2026-12-20)

User's decision (2026-12-20): "Geen connection meer met Progressa maar echt een harde
link." Quantivita and Progressa become two front-ends on **one account and one Postgres
database**. There is no "Connect Progressa" step, no link codes, no bridge API and no JSON
fallback at the end of this. This supersedes §2.3 (option (a)) and Phases 10-13.

### 10.1 What changes compared to today

| Today (connect model) | Hard link |
| --- | --- |
| Two identities: Quantivita `qv_<hash>` + Supabase `user_id`, joined by a link | One identity: Supabase `auth.users.id` (uuid) is the account for both apps |
| Link via `progressa://quantivita-connect`, link codes, `exchange-code`/`refresh-token` | Removed. Signing in to Quantivita *is* signing in to the shared account |
| Quantivita reads Progressa workouts over HTTP (`progressa-quantivita-api`) | Quantivita server reads/writes the shared Postgres directly (`shared-db.js`, already written) |
| Per-account JSON files are authoritative, Postgres is a best-effort copy | Postgres is authoritative for everything; JSON is migrated once, kept read-only as backup, then deleted after approval |
| Training tab only works after linking (`ProgressaLinkPrompt`) | Training tab always works; every Quantivita user has Training data (possibly empty) |
| Progressa-tokens stored in Quantivita JSON | Gone; no tokens between the apps |

### 10.2 Why this is feasible (facts found in the code)

- Both apps are in the same Apple Developer team (`85RT3VH5D8`), so Sign in with Apple
  returns the **same `sub`** in both apps.
- Progressa already signs in with Apple through Supabase (`ProgressaClient.signInWithApple`,
  `grant_type=id_token`), so Supabase stores that `sub` in `auth.identities`.
- A Quantivita account id is `qv_` + sha256(Apple sub)[0..24]
  (`accountIdForAppleSubject`). So for every Progressa user who signed in with Apple we can
  compute their Quantivita account id **server-side, without the user doing anything**.
  Users who used Progressa with email/password and Quantivita with Apple are matched via the
  existing link (if any) or at their next sign-in (see 10.4).
- The schema (§2.7), DAL (`shared-db.js`), reconciliation and Training write path already
  exist and are tested; they just run behind `isSharedDbConfigured()` and assume a link.

### 10.3 Target design

**Identity / auth**
- QuantivitaNative signs in with Apple **through Supabase** (same `grant_type=id_token` call
  Progressa uses, Supabase Apple provider gets `com.bryandijkh.quantivita` added as an
  allowed client id). The app sends the Supabase access token to the Quantivita server.
- The Quantivita server verifies that Supabase JWT (instead of the Apple JWKS directly) and
  keeps issuing its own `qv_session` cookie / MCP OAuth tokens, now carrying `userId`
  (uuid). Web login on the server (`/auth/apple` callback) does the same exchange
  server-side so the dashboard and MCP OAuth flow keep working.
- `quantivita_accounts` keeps its `id` (legacy `qv_…`) only as a migration lookup key;
  `progressa_user_id` is renamed in meaning to "the user" and becomes `NOT NULL unique`.
  All new Quantivita-owned tables key on `user_id uuid references auth.users`.

**Data**
- Workouts: one `workouts` table for both apps (already the §2.2 design). Quantivita's
  HealthKit/manual/Strava workouts are rows with `source` `healthkit` / `quantivita` /
  `strava`; Progressa strength workouts are the same rows Progressa already writes —
  Quantivita no longer caches a flattened copy.
- Health daily data: `health_daily_entries` re-keyed on `user_id`.
- Integrations (Strava tokens): `quantivita_integrations` re-keyed on `user_id`,
  still app-level encrypted.
- Stores not yet covered by §2.7 that must get tables before JSON can go: profile
  (`data.profile`), `deletedWorkoutIds`, `lastHealthSyncAt`, Merge Lab merges
  (`readMerges`), Strava enrichment cache (`<id>.strava-enrichment.json`), training plans
  (`training-plans.js`), MCP OAuth clients/tokens (currently in memory —
  `oauthClients` Map). Phase B inventories these precisely.
- RLS: add `select` policies so a user can read their own Health rows with their own JWT
  (lets Progressa show Health data later); writes stay through the Quantivita server's
  service role, as today.

**What disappears**
- `Progressa/progressa-quantivita-api` (bridge service, link codes, deep link).
- Quantivita routes `/integrations/progressa/*` and `/api/me/progressa/*` (replaced by
  shared-DB reads; kept as thin aliases for one release so old app builds keep working).
- `ProgressaAuthService` / `connectProgressa()` / `ProgressaLinkPrompt` in QuantivitaNative,
  and the "Connect Quantivita" UI in ProgressaNative.
- `readUserData`/`writeUserData` JSON storage (after the cut-over is verified).

### 10.4 Migrating existing accounts

Run once, dry-run first, then with explicit approval (same gate as §4):
1. Backup: `pg_dump` of the Supabase DB + tarball of `QUANTIVITA_DATA_DIR`.
2. Build the mapping `qv_<hash> → auth.users.id`:
   a. Existing link in `accounts.json` (`progressa.userId`) — wins if present.
   b. Else: Apple identities in `auth.identities` → hash their `sub` → match.
   c. Else: no match → account is migrated **lazily** at its next sign-in (the server
      computes `qv_<hash>` from the Apple sub, finds the legacy JSON, imports it into the
      new Supabase user, marks it migrated). No shadow users are created up front.
   d. Conflicts (one `qv_` mapping to two users or vice versa) are reported, never
      auto-resolved.
3. Import per mapped account: workouts (reusing `backfillOnLink`/dry-run skip rules),
   daily entries, integrations, and the new tables from 10.3. Idempotent on
   `(user_id, quantivita_workout_id)`.
4. Validation report: per account counts JSON vs Postgres, plus spot-check of the
   Progressa strength workouts showing up exactly once in Quantivita.

### 10.5 Phases (each reviewed before the next)

- **A — Decisions** (10.6) answered by the user. No code.
- **B — Inventory + schema v2**: list every per-account JSON store; migration
  `…_quantivita_hard_link.sql` adding `user_id` keys, the missing tables, RLS read
  policies. Tested on local Postgres like Phase 3.
- **C — Auth**: Supabase-based sign-in in QuantivitaNative + server JWT verification,
  session/MCP tokens carry `userId`. Old Apple-only path stays working during transition
  (dual-read: legacy `qv_` session → resolves to `userId` via `quantivita_accounts`).
- **D — Storage switch in the server**: a `UserStore` interface with a Postgres
  implementation; every `readUserData`/`writeUserData`/`readAccounts` call site moves to it.
  Feature flag `QUANTIVITA_STORAGE=json|postgres`. Full `npm test` against both.
- **E — Migration tooling**: extend the dry-run script with the mapping (10.4), plus the
  real import script and validation report. Run against a copy of production data.
- **F — Staging cut-over**: Supabase env vars in `release/services.json` + GitHub Secrets
  (`docs/git-flow.md`), apply migration to a staging/copy DB, run import, flip flag,
  smoke-test app + desktop + MCP tools.
- **G — Production cut-over** (explicit approval): backup → apply migration → import →
  flip to `postgres` → validate. Rollback = flip flag back to `json` (JSON is untouched).
- **H — Clean-up** (separate approval, ~2 weeks later): remove connect flow from both
  apps, retire `progressa-quantivita-api`, delete JSON storage code and files.

### 10.6 Open decisions (the user's to make)

1. ~~**Auth provider**~~ — **decided 2026-12-20: Supabase Auth is the single identity for
   both apps** (design in 10.3).
2. ~~Email/password Progressa + Apple Quantivita, no link~~ — **decided: one-time
   "merge accounts" screen in QuantivitaNative** (sign in with the Progressa account, the
   server merges the legacy Quantivita data into that Supabase user). Added to Phase C.
3. ~~Database access~~ — **decided: keep `supabase-js`** (service role, PostgREST), as in
   `shared-db.js`. No new dependency.
4. ~~Service-role key~~ — **decided: a separate key/secret for `quantivita-mcp`**, rotated
   independently of the bridge service. Set up in Phase F.
5. ~~Health data in Progressa~~ — **decided: readable only** (RLS `select` policies in
   Phase B); no Progressa UI in this effort.

Phase A is complete (2026-12-20). Next: Phase B.

### 10.7 Phase B — inventory + schema v2 (done 2026-12-20, not applied anywhere live)

**Inventory of everything the Quantivita server persists today** (`services/quantivita-mcp/
server/src`, all keyed by the legacy account id; files under `QUANTIVITA_DATA_DIR`):

| Store | Contents | Target table |
| --- | --- | --- |
| `accounts.json` | sync-token hash, `appleLinked`, Progressa link tokens, Strava tokens | `quantivita_accounts` (legacy id → user), `quantivita_integrations` (Strava); Progressa tokens dropped |
| `<id>.json` `profile`, `integrations`, `lastHealthSyncAt` | schemaless app profile, app-side integration flags | `quantivita_profiles` |
| `<id>.json` `daily[]` | schemaless per-day payload (vitals, scores, nutrition, aliases like `hrv`/`hrvMs`) | `health_daily_entries.data` (jsonb, source of truth) + generated typed columns |
| `<id>.json` `workouts[]` | schemaless workout payload incl. large sample arrays | `workouts` row + `workout_health_metadata` (as in Phase 5) + `quantivita_workout_details` (`payload`, `telemetry`) |
| `<id>.json` `deletedWorkoutIds[]` | HealthKit tombstones | `quantivita_deleted_workouts` |
| `<id>.merges.json` | Merge Lab combinations (soft-undo) | `quantivita_workout_merges` |
| `<id>.plans.json` | plan library: plans, sessions, templates, proposals, events, settings | `quantivita_plan_libraries` (one jsonb document + `revision` for optimistic writes) |
| `<id>.settings.json` | heart-rate settings | `quantivita_profiles.settings` |
| `<id>.strava-enrichment.json` | match state per Health workout, activity cache, athlete cache | `quantivita_strava_links`, `quantivita_strava_activities`, `quantivita_integrations.cache` |
| memory: `oauthClients`, `oauthCodes` | MCP OAuth client registration and auth codes (lost on restart) | `quantivita_oauth_clients`, `quantivita_oauth_codes` |

Not persisted and staying that way: MCP access tokens and `qv_session` (stateless HMAC),
Apple web-login state (10 min), MCP transports, Strava sync dedup, rate-limit counters.
Computed at read time, not stored: `merge`/`duplicateSources`, calibrated strain,
`stravaEnrichment` on workouts, Progressa attachment fields (`progressaDetails` etc.),
week progress. `<id>.strava-uploads.json` is dead (only ever deleted).

**Migration**: `ProgressaNative/Database/migrations/20261220_quantivita_hard_link.sql`, on top
of `20261207_quantivita_shared_db.sql`:
- Every Quantivita table is keyed on `user_id uuid references auth.users on delete cascade`,
  so deleting the Supabase user deletes all Quantivita data (today's account delete never
  touched Supabase).
- `quantivita_accounts.progressa_user_id` → `user_id`, `NOT NULL`; plus
  `legacy_token_hash`, `apple_linked`, `migrated_at`. Unlinked v1 rows are dropped (they
  are migrated from JSON at first sign-in instead).
- `workouts.quantivita_account_id` dropped; idempotency index is now
  `(user_id, quantivita_workout_id)`.
- `health_daily_entries` and `quantivita_integrations` are rebuilt with the new key; any v1
  rows of linked accounts are copied over, not lost.
- `quantivita_apple_account_map()` (security definer, `service_role` only) returns
  `(quantivita_account_id, user_id)` for every Apple identity, using the same hash as
  `accountIdForAppleSubject()` — verified equal to Node's output. This is step 10.4.2b.
- RLS: users can `select` their own rows in every table except `quantivita_integrations`
  and the OAuth tables (decision 5); there are no write policies, so writes go through the
  server's service role only.

**Tests**: `tests/quantivita_hard_link_fixture.sql`, `tests/quantivita_hard_link_seed_v1.sql`,
`tests/quantivita_hard_link.sql`, run on a disposable Postgres 16 in the order given in the
test file's header: v1 conversion, generated columns (aliases, bad values, updates),
per-user idempotency, checks, cascades on workout and user delete, the Apple map hash and
its grants, and RLS (own rows only, no writes, no tokens). All pass.

**Known consequences for later phases**:
- `shared-db.js` still writes `quantivita_account_id`; it is inert in production and moves
  to `user_id` in Phase D (with the `UserStore` switch).
- Health-originated rows in `workouts` become visible to ProgressaNative's own workout
  queries (accepted in §2.2). If Progressa should keep showing only strength sessions, its
  queries need a `source` filter — check this in Phase F before cut-over.
  **Resolved in Progressa 2.5.1**: `ProgressaClient.fetchWorkouts`/`fetchWorkout` filter on
  `quantivita_workout_id=is.null`, like the MCP's `readSharedWorkoutsWithClient`. Before
  that, every Quantivita Health workout showed up in Progressa as an empty workout.
- Legacy accounts that are not Apple-based (device ids) can only be claimed through the
  merge screen (Phase C), since there is no Apple `sub` to match.
- `dry-run-shared-db-migration.js` treats `.plans.json`/`.settings.json`/
  `.strava-enrichment.json` as account files; fix in Phase E.

### 10.8 Phase C — one sign-in (done 2026-12-20, inert until Phase F)

Kept deliberately small: the app still talks to the server with its legacy `accountId` +
sync token, and data stays in JSON (Phase D moves it). What Phase C adds is the **binding**
of that account to the one Supabase user both apps share, proven from both sides (sync token
for the Quantivita account, Supabase access token for the user).

**Server** (`services/quantivita-mcp/server`):
- `src/identity.js` — `accountIdForAppleSubject` (now the single copy; `server.js` imports
  it), Supabase user verification via `auth.getUser` with the service-role client (works with
  both HS256 and asymmetric Supabase keys, no JWT secret needed; only called at bind/merge),
  and the binding/merge rules. Invariant: an Apple-derived account (`qv_<24 hex>`) is only
  ever bound to the Supabase user that owns that Apple identity; device accounts
  (`qv_local_…`) may bind to any proven user.
- Routes: `GET /api/auth/shared-signin` (public: `{ enabled, supabaseUrl, supabaseAnonKey }`;
  the app reads the Supabase settings from here, so nothing is hard-coded in the app),
  `GET|POST /api/users/:accountId/identity`, `POST /api/users/:accountId/identity/merge`.
  Binding is written to `accounts.json` (`userId`, `boundAt`) and to `quantivita_accounts`.
  All answer `enabled:false` / 503 until `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` **and**
  `SUPABASE_ANON_KEY` are set for this service.
- Tests: `test/identity.test.js` (rules, Supabase call shapes, routes while disabled);
  full `npm test` 159/159.

**Database**: `ProgressaNative/Database/migrations/20261221_quantivita_identity_merge.sql`
(after 20261220):
- `quantivita_user_is_empty(uuid)` — no row in any `public` table with a `user_id` column,
  ignoring `quantivita_accounts`. Generic on purpose, so new Progressa tables are covered.
- `quantivita_merge_apple_user(from, to)` — moves the fresh user's Apple identity and
  Quantivita mapping onto the existing user, updates `raw_app_meta_data.providers`, deletes
  the fresh user. Refuses (and changes nothing) unless `from` has only Apple identities and
  no data, and `to` has no Apple identity yet. Writes to `auth.*` directly — acceptable on
  the self-hosted project, but re-check against the live GoTrue version in Phase F.
- Both `service_role` only. Tests: `tests/quantivita_identity_merge.sql`, all pass.

**App** (`QuantivitaNative`):
- `Services/SharedAccountService.swift` — Supabase Auth token calls (Apple `id_token`,
  email/password, refresh), session in the Keychain (`KeychainAccountDataStore(key:
  "shared-session")`), Apple nonce helpers.
- Sign in with Apple now sends a hashed nonce and passes the identity token on. After the
  existing register call, `AppModel.linkSharedAccount` signs in to Supabase with the same
  Apple ID and binds the account. Best-effort: when it fails the Apple sign-in still works.
- When the bind reports a brand-new empty user, `AccountMergeSheet` offers "Already use
  Progressa?": email + password of the Progressa account → server merge → the app keeps the
  Progressa account's session from then on.
- Sign out and account delete clear the shared session.
- Tests: `SharedAccountTests` (4) + `AccountMigrationTests`, built and run on an iOS 27.2
  simulator. The merge sheet was not tried in the simulator UI, because it needs a
  configured server.

**Needed before this does anything (Phase F checklist)**:
- Supabase Apple provider: add `com.bryandijkh.quantivita` to the allowed client IDs
  (next to Progressa's).
- Secrets for `quantivita-mcp`: its own service-role key (decision 4) and the anon key,
  plus `SUPABASE_URL`; list them in `release/services.json` / `docs/git-flow.md`.
- Apply 20261207 → 20261220 → 20261221 in order.

### 10.9 Phase D — server storage in Postgres (done 2026-12-20, off by default)

`QUANTIVITA_STORAGE=json|postgres` (default `json`, anything else refuses to start; `postgres`
without `SUPABASE_URL` + `SUPABASE_SERVICE_ROLE_KEY` refuses to start too). In `postgres`
mode the choice is **per account**: only accounts bound in Phase C (`accounts.json[..].userId`)
read and write Postgres; unbound accounts keep their JSON files, so nothing breaks for anyone
who has not signed in again yet.

- `src/postgres-store.js` — the JSON documents (health doc, merges, settings, plan library,
  Strava enrichment) mapped onto the §10.7 tables. Workouts: one `workouts` row (source
  `quantivita`, always with an `end_time` so the one-active-workout index never trips) plus
  `quantivita_workout_details` (payload; samples/streams split off into `telemetry`). The app's
  copies of Progressa workouts (`progressa:<id>`) attach their payload to the existing
  Progressa row and never create or delete a `workouts` row. Writes only send the rows that
  changed (diff against the last read), in chunks of 100; reads page by 1000 (PostgREST cap).
  Assembled documents are cached in memory per user — **assumes a single server instance**.
- First access of a bound account imports its JSON files once, additively (union by id/date;
  values already in Postgres win), then sets `migrated_at` in `quantivita_accounts` and
  `migratedAt` in `accounts.json`. The JSON files are never written or removed in postgres
  mode: they are the rollback (switch back to `json`; anything written in Postgres since is
  then not visible until switched again).
- Account delete in postgres mode removes Quantivita's rows only, never the shared Supabase
  user or any Progressa data. Whether deleting Quantivita should delete the shared user is a
  Phase H product decision.
- `20261221` changed with this phase (still applied nowhere): because the import puts data on
  the fresh Apple user right after binding, `quantivita_user_is_empty` now ignores Quantivita's
  own rows (`quantivita_*`, `health_daily_entries`, `workouts` with `quantivita_workout_id`),
  the merge **moves** those rows to the target user, and refuses when the target already has
  Quantivita data (`quantivita_user_has_quantivita_data`).
- `src/shared-db.js` follows the v2 schema (`user_id` instead of `quantivita_account_id` /
  `progressa_user_id`).
- Tests: `test/postgres-storage.test.js` runs the real server in postgres mode against an
  in-memory PostgREST (`test/fixtures/fake-postgrest.js`, which mimics timestamptz output and
  unique violations) and checks every read endpoint answers exactly like a JSON-mode server on
  the same legacy files — unbound, after import, after writes, after a restart — that legacy
  files stay byte-identical, and that delete leaves the Progressa workout alone. `npm test`
  162/162; SQL chain (20261207 → 20261221 + tests) passes on Postgres 16.
- **Not tested here**: real PostgREST/GoTrue (no Docker on this machine) — first thing in
  Phase F on staging, together with the row counts per table after importing a copy of the
  production `data/` directory.

### 10.10 Phase E — migration tooling (done 2026-12-20, not run against real data)

`services/quantivita-mcp/server/scripts/migrate-to-postgres.js` replaces the Phase 4
dry-run script for this plan (that one targets the superseded v1 link and stays as-is).
Needs `SUPABASE_URL` + `SUPABASE_SERVICE_ROLE_KEY`; three modes:

- **plan** (default, read-only): maps every account (§10.4) using `accounts.json`,
  `quantivita_apple_account_map()` and `quantivita_accounts`. Outcomes per account:
  `migrated` (bound and imported already), `import` (bound, not imported), `bind_and_import`
  (Apple identity found, or a device account's old link code), `bind_only` (no data file),
  `lazy` (Apple account without a Supabase user yet: the server migrates it at the next
  sign-in), `merge_at_sign_in`, `stays_json`, `skip` (data file without registry entry) and
  `conflict` (Apple user ≠ binding / old link / `quantivita_accounts` row, or one Apple
  identity on several users). Exit code 2 when there are conflicts.
- **apply** (`--apply --confirm-backup`): binds (`quantivita_accounts` + `accounts.json`
  `userId`/`boundAt`) and imports with the server's own import (`src/legacy-import.js`, now
  shared), sets `migratedAt`, then validates each account. Idempotent: a second run writes
  nothing. **Stop the server while it runs** (both write `accounts.json`). Data files are
  never written or removed.
- **validate** (`--validate`): per migrated account, everything in the JSON files must be in
  Postgres (dates, workout ids, tombstones, merges, Strava links/activities, settings, plan
  library) and every Progressa workout appears at most once. Copies of Progressa workouts
  whose row was deleted in Progressa are counted, not failed. Exit code 2 on any failure.
- `--only <accountId>` limits a run to one account; `--out <file>` writes the report.
  The report holds ids and counts only, no health values.

Deliberate deviations from §10.4:
- An Apple account whose only link is the old Progressa link code (to a user without that
  Apple identity) is **not** bound up front: that would break the §10.8 invariant. It is
  reported as `merge_at_sign_in`; the app's merge screen handles it.
- Several accounts on one user (for example an old device account linked to the same
  Progressa user) are listed under `usersWithSeveralAccounts`, not treated as a conflict:
  the import is additive by design.

Tests: `test/migrate-to-postgres.test.js` (plan rules, validation, a full plan → apply →
re-apply → validate run against the in-memory PostgREST). `npm test` 166/166.
Not done here: running it on a copy of the production `data/` directory and a staging
database. That belongs to Phase F.

### 10.11 Phase F — staging on the homeserver (done 2026-12-20)

Everything lives on the homeserver, bound to 127.0.0.1 only:
- Backups (also the Phase G starting point): `~/backups/hard-link-2026-12-20/`
  (`prod-full.dump` = full `pg_dump -Fc`, `prod-public.sql`, `prod-auth-data.sql`,
  `quantivita-data.tgz`, plus the staging reports and staging-only sync tokens). Mode 600.
- Staging Supabase: `~/server/stacks/supabase-staging` (db + auth + rest + kong, Kong on
  `127.0.0.1:54400`, own JWT secret/keys in its `.env`, no SMTP so it can never mail real
  users, `com.bryandijkh.quantivita` added to the Apple client ids, network pinned to
  `10.77.30.0/24` because Docker's default pools are exhausted). `reset-staging.sh` there
  rebuilds it from the backup and applies `migrations/*.sql`.
- Staging Quantivita: `~/stacks/quantivita-staging`, this branch twice: `pg`
  (`127.0.0.1:18089`, postgres mode) and `json` (`127.0.0.1:18090`, the reference).
  `PROGRESSA_API_BASE_URL` points nowhere so staging can never call production.

Production at the time: v1 schema only (20261207), 382 users (375 with Apple), 61 public
tables, Quantivita data 18.5 MB (4 accounts with data, 1 without, plus `demo.json`).
The staging copy matched production on tables, functions, policies, triggers, indexes,
constraints, row counts and grants.

Run: plan → 4 `bind_and_import`, 1 `stays_json`, 1 `skip` (`demo.json` has no registry
entry), no conflicts; one user has two accounts (the main account and an old device
account linked to the same Progressa user). Apply → 4 applied, 4 validated, 0 failures.
Every read endpoint answers identically in postgres and json mode for the three
single-account users; the two accounts sharing a user now both see the union (by design:
14 extra daily values from the device account).

Found and fixed on staging (none of it was visible in the local tests):
1. **Function privileges**: Supabase grants execute on every new `public` function to
   `anon`/`authenticated` by default, so `revoke … from public` left
   `quantivita_merge_apple_user` and the others callable by anyone with the anon key.
   Both migrations now revoke from those roles too; the test fixture now copies
   Supabase's default privileges so this is caught locally. Verified on staging: 401.
2. **Numeric start times**: older app builds stored `startTime` as Unix seconds (8
   workouts in one account). The server already read those; the Postgres store crashed.
   It now reads them like the server's `numericTime()`.
3. **Order of workouts with the same start time**: duplicate grouping depends on arrival
   order, which Postgres did not keep (6 ties in one account changed the primary workout).
   `quantivita_workout_details.seq` (identity, first insert) now keeps it.

Also found: `<id>.training.json` (run category confirmations, last written 2026-10-29) is
written by no code in this repository's history. It is left on disk, not migrated.

Public access for app testing (home network only, decided 2026-12-20): staging holds
every user's real password hash, so it is never open to the internet.
- DNS (Cloudflare, DNS only): `supabase-staging.bryandijkh.com` and
  `api-staging.quantivita.bryandijkh.com` → the home IP.
- nginx-proxy-manager proxy hosts → `192.168.178.20:54400` (Kong) and
  `192.168.178.20:18089` (pg server), both behind the access list "Staging – home only"
  (allow the home public IP and `192.168.178.0/24`, deny the rest). NPM sees real client
  IPs; devices at home arrive as the home public IP. If that IP changes, update the list.
- The server tells the app `SUPABASE_PUBLIC_URL` instead of its internal `SUPABASE_URL`.
- Debug builds of the app take `-QuantivitaAPIBaseURL https://api-staging.quantivita.bryandijkh.com`
  as a launch argument (https only; release builds always use production).
- The staging copy has its own sync tokens, so an app that was signed in to production
  must sign in again (a fresh simulator install is simplest).

Both points that were open before Phase G are settled in §10.12.

**Not in Phase C, on purpose**: `qv_session` cookies and MCP tokens still carry the legacy
`accountId` (they resolve to the user via the binding once Phase D reads by `user_id`);
the Progressa connect flow still exists (removed in Phase H).

### 10.12 Phase G — production cut-over (done 2026-12-20)

Released as Quantivita MCP 0.15.0 (#116 into `develop`, #117 into `main`, tag
`quantivita-mcp-v0.15.0`). v0.14.0 does not work with the new schema and 0.15.0 does not
work with the old one, so the migration and the deploy went live in one window.

Order, as run:
1. Backup to `~/backups/hard-link-phase-g-20261220-1603/` on the homeserver: full DB
   dump, auth data, and the data volume before and after the import.
2. Stopped `quantivita`, applied 20261220 and 20261221 to production Supabase (the same
   files as staging, checked by hash), pushed the tag, and the deploy workflow started
   0.15.0 in `json` mode.
3. Stopped the server again and ran `migrate-to-postgres.js`. The plan matched staging
   (4 `bind_and_import`, 1 `stays_json`, `demo` skipped, no conflicts), then 4 were
   applied, and validation found 0 failures.
4. Set `QUANTIVITA_STORAGE=postgres` and `SUPABASE_ANON_KEY` in `~/stacks/quantivita/.env`
   (the previous `.env` is kept as `.env.bak.<time>`) and started the server.

Downtime: about 2.5 minutes over two short stops.

Checks:
- A store-level comparison: every daily date and stored workout id in the JSON files is
  in Postgres (for example 758 days and 1232 workouts on the largest account).
- Health and the public `https://api.quantivita.bryandijkh.com/healthz` return 200.
- `shared-signin` is enabled.
- With the production app signed in, reads and writes return 200, and a plan-library
  write landed in Postgres. The logs show 0 errors.

Rollback: set `QUANTIVITA_STORAGE=json` and restart. The JSON files are untouched, but
writes made since the cut-over exist only in Postgres. Going back to 0.14.0 needs the
DB dump from step 1.

Deviation from decision 4 in §10.6: the service still uses Supabase's own service-role
key, not a key of its own.

Missed in this cut-over, fixed 2026-12-21: the production auth's Apple client ids
were never extended the way staging's were (§10.11). Production GoTrue still allowed only
`com.bryandijkh.progressa.signin,com.bryandijkh.progressa`. Accounts that were already
bound kept working, but a fresh Apple sign-in in Quantivita failed to link. The app showed
"linking with Progressa failed: Sign-in failed (400)", and the auth log showed
`Unacceptable audience in id_token: [com.bryandijkh.quantivita]`. Fix:
- In `~/server/stacks/supabase/.env` on the homeserver, `APPLE_CLIENT_ID` is now
  `com.bryandijkh.progressa.signin,com.bryandijkh.progressa,com.bryandijkh.quantivita`.
  The old file is kept as `.env.bak-20261221`.
- Only the auth container was recreated: `docker compose up -d --no-deps auth`.

Every app that sends an Apple ID token to this auth must have its bundle id in
`APPLE_CLIENT_ID` (it becomes `GOTRUE_EXTERNAL_APPLE_CLIENT_ID`). Check this for every new
environment or a new app target.

Phase H (clean-up) needs separate approval.

### 10.13 Training plans in Progressa (built 2026-12-30)

Training belongs in Progressa, health in Quantivita. Both apps, and AI assistants, use the same
stored library (`quantivita_plan_libraries`); nothing is copied or converted.

**Sign-in.** Progressa sends its Supabase access token to the Quantivita server
(`/api/progressa/training-plans`, `src/progressa-plans.js`). The server asks Supabase whose token
it is and uses only that user id; no account id is sent, so there is none to guess. Without a
Quantivita account, or without Sign in with Apple, a user simply gets a library of their own. A
user whose Apple identity matches a Quantivita account that is not linked yet is linked on first
use, so older plans appear. In `json` storage mode the routes answer 503.

**Sync.** Progressa keeps a protected copy per user and uploads only what changed since the last
answer. A plan is saved only when its `revision` is the current one; otherwise the server's plan
stays and the app says so. An offline phone or an old library can therefore not overwrite newer
plans. The Quantivita routes keep working on the same library.

**Linking an Apple sign-in later.** `20261230_progressa_plan_merge.sql` lets
`quantivita_merge_apple_user` join two plan libraries. Without it, linking is refused when the
other user already has plans; nothing else depends on it. Not applied to production.

**Order.** Server first, then Progressa, then the removal of training from Quantivita.

**Open.** Deleting the Quantivita account also deletes this shared library.

### 10.14 Training statistics and weekly goals in Progressa (built 2026-12-30)

Strength progress, Progress Index and Performance are under Stats; the weekly goals are on the
Workouts tab. The numbers are the ones Quantivita shows for the same data.

**One calculation each.** The Progress Index (`progress_index`) and the weekly goals
(`week-progress.js`) stay on the server and are shared. Strength progress and Performance are
calculated in the app: `StrengthProgressMath.swift` and `PerformanceMath.swift` moved from
Quantivita with their tests, and the Quantivita copies go when training leaves that app. Until
then a change to a formula has to be made in both. (Superseded by §11: Performance stays in
Quantivita.)

**Sign-in.** As in 10.13: only the Progressa access token says whose data it is
(`src/progressa-session.js`, shared with the plans; routes in `src/progressa-analysis.js`).

| Route | Gives |
| --- | --- |
| `GET /api/progressa/strength-history?from=` | Strength logs, at most 200 |
| `GET /api/progressa/progress-index?from=&to=` | Index per exercise and the logged days |
| `GET /api/progressa/training-progress` | Weekly goals calendar |
| `GET /api/progressa/performance` | FTP, power per workout from Strava, combined workouts |
| `POST /api/progressa/performance/strava` | Looks up at most 10 workouts on Strava |

**Runs and rides** come from Apple Health on the phone. iOS asks for access when the user taps
Connect Apple Health on Performance, not before. Routes and heart rate stay on the phone; of a
workout that Strava wrote, the id, start time and length are sent to find its power data. Someone
without a linked Quantivita account, or without Strava there, sees no power curve bests or FTP.

**Order.** Server first, then Progressa. No migration.

### 10.15 Progressa Pro (built 2026-12-30)

Progressa sells Pro through the App Store (`progressa_pro_monthly_billing`,
`progressa_pro_annual_billing`). The server checks what Apple signed (`src/apple-signed-data.js`,
Apple's own library and root certificate); the database decides what it means
(`20270101_progressa_pro_subscriptions.sql`, see `ProgressaNative/Database/README.md`).

| Route | Does |
| --- | --- |
| `GET /api/progressa/subscription` | The subscription of the signed-in user |
| `POST /api/progressa/subscription` | Takes `{ signedTransaction }` from StoreKit 2 after a purchase or restore |
| `POST /api/apple/app-store-notifications` | App Store Server Notifications V2: renewal, expiry, grace period, refund |

**Whose purchase.** A purchase belongs to the first user who presents it. The app sends the user id
as `appAccountToken`; a purchase with another user's id is refused. Purchases from app version 1.6.2
have none.

**Manual grants** and Apple run side by side; access lasts until the later of the two.

**Sandbox** purchases (TestFlight, App Review) give Pro too, but never hide a running real one.

**Apple's servers.** The certificates are checked for revocation at `ocsp.apple.com`, so the server
needs to reach that address. If it cannot, it answers 503 and the purchase can be sent again.

**Order.** Migration, server, the notification URL in App Store Connect, then the app.

## 11. Training lives in Progressa, health in Quantivita (2026-12-30)

The user decided that training belongs in Progressa and health in Quantivita. Progressa is for
strength only, and Quantivita records no workouts at all: runs and rides come in through Apple
Health and Strava and keep counting. Both apps keep
sharing one account and one database, so no data moves: plans and workouts already live on
the server.

Release order: server, Progressa with all training features in TestFlight, then the Quantivita
version without Training.

**Removed from Quantivita on the iPhone:** the Health/Training switch, plans, calendar and
proposals, logging strength workouts, live outdoor recording on the iPhone with its Live
Activity, strength progress and Progress Index, and linking a workout to
Apple Health by hand.

**Kept:** the log and workout details, including strength workouts from Progressa with their
exercises and sets (read-only; name and times can be corrected), training load, merging,
Strava, HealthKit sync, Mind and the vitals widgets. Performance (fastest times, power curve and
efficiency of runs and rides) moved from Training to Trends. A Progressa workout without a matching
Health activity gets its own row in the log (`AppModel.logWorkouts`) and stays out of the
scores. You → Progressa opens the app.

**Mac:** keeps the Plan and Strength pages, the week plan, the strength insights and the exercises
of a workout. It reads them from the shared account and changes nothing: plans are made and
workouts are logged in Progressa.

**Apple Watch:** records no workouts any more. It keeps Body Battery, recovery and sleep, the
Body Battery widget and mindful sessions. Those measure heart rate through a workout session, so
the `workout-processing` background mode stays; the location permission is gone.
`ProgressaWorkoutLinker` still pairs any Health recording with a Progressa workout by time.

**Live workout on the Mac:** the iPhone forwarded what the watch was recording. Nothing sends
that any more, so the Mac's live card stays empty. The card and the server route are still there.

**Updating with something unfinished** (all can go once every install is past this version):
- `PlanHandoff` uploads the plan library an older version left on the device, then deletes
  that file. The file stays while the server can't be reached. Sessions and templates the
  server already knows are never overwritten.
- `TrainingHandoff` keeps a strength workout that was still running. A bar above the tab bar
  opens it, to save typed sets, continue in Progressa or finish it.
- `WatchLeftoverWorkout` picks up a workout the watch was still recording: it keeps running until
  the user taps End and save, or Discard. Its GPS route is lost, as after any restart before.

**Plans are strength only.** Plans contain strength training only. The server holds MCP clients
to that: `create_plan`, `replace_plan`, `validate_plan` and `update_plan` refuse a running, cycling
or hybrid plan or day, and any distance, duration, pace, heart-rate or power target, with
`validation_failed` and the reason. `get_plan_schema` offers strength only.

Runs and rides that were already in a plan are kept; nothing was converted or removed:
- Both app routes store what the app sends, whatever the kind of day, so also a plan an app made
  offline before this rule.
- `update_plan` still renames, reschedules and removes them, and edits the strength days next to
  them. `update_day {kind: "strength"}` turns one into a strength day and drops its target.
- `get_plan`, the week plan on the Mac and the weekly calendar still show them.
- A proposal from before this rule that adds or changes a run or ride can no longer be accepted,
  only dismissed. Undo restores the plan as it was, runs and rides included.

The weekly goals (`src/week-progress.js`) count logged workouts, never planned ones: the run goal
stays part of `weekOk`. Planned runs and rides only decide whether a day without training reads
`planned`, `missed` or `rest`. On the Mac a planned run also names the kind of the run done that
day (`plannedRunKinds`); without the planned day the kind is derived.

Two fields let the app tell strength from the rest; both are additions, older versions ignore them:
- `weeks[].days[].strengthDone` (boolean) in the weekly goals: strength was trained that day, by the
  same rule as `strengthSessions`. `status` stays `done` for a day with only a run or ride.
- `proposals[].changeKinds` (list of lists), one entry per change in the order of `changeSummaries`:
  the kinds (`strength`, `running`, `cycling`, `hybrid`) of the days it touches, before and after.
  Empty for a change to the whole plan. Older proposals have it too.

**Server:** `/training/*` and `/training-plans` stay. Older Quantivita versions and the
handoff use them. The Mac reads plans and strength workouts through `/mac/*`.
