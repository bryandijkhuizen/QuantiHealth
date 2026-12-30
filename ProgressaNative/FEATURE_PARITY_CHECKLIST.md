# Progressa Flutter to Native iOS Feature Parity

This is the authoritative migration checklist. A feature is user-ready only after all applicable gates are met.

Status: `[x]` native implementation present, `[~]` partial, `[ ]` missing.
Gates: `T` automated tests, `L` verified against live backend, `D` verified on a physical iPhone.

## 1. Authentication and onboarding

- [x] Email/password sign-in. `T`
- [x] Sign in with Apple and nonce validation. `T`
- [x] Restore and refresh sessions from Keychain. `T`
- [x] Personal-details onboarding. `T`
- [x] Registration flow with confirmation redirect. `T`
- [x] Forgotten/reset-password and native deep-link recovery flow. `T`
- [x] Sign out.
- [x] Account deletion request.

## 2. App shell and home

- [x] Native tab shell: Feed, Workouts, Stats, Measurements, Me.
- [~] Home feed and own workout overview; Flutter news banner, combined dashboard and premium presentation remain.
- [~] Unread badge (tab, inbox, app icon) and routing of notifications and profile links; other Flutter routes remain.
- [ ] Changelog/news presentation.

## 3. Workouts

- [x] Cached workout list and pull-to-refresh. `T`
- [x] Lazy detail loading to avoid full-history timeouts. `T`
- [x] View title/date/source/location, exercises and sets. `T`
- [x] Preserve repeated and empty exercise blocks and server ordering. `T`
- [x] Legacy sets without valid block IDs remain visible and migration SQL exists. `T`
- [x] Instant workout creation: "Add workout" creates the workout immediately (no save-first form) and opens the workout detail screen, with an empty state prompting the first exercise. `T`
- [x] Create, rename and delete workouts. `T`
- [x] Add/search/create custom exercises.
- [x] Add/edit/delete sets: reps, weight, RIR, side and warm-up.
- [x] Two-step add-exercise wizard: search-first selection (no full-catalogue dump), then an editable per-set weight/reps table seeded from the previous workout's set structure (or last-used weight, or blank) before confirming. `T`
- [x] Sets are edited inline (weight/reps, autosaving) directly in the workout overview, not only via a modal.
- [x] Metric/imperial weight conversion.
- [x] Reorder and remove exercise blocks.
- [~] Offline cache; pending offline mutation queue/replay remains.
- [~] Last-used weight and previous set-structure suggestion exist; a dedicated exercise history/previous-logs list view remains.
- [ ] Workout insights and per-exercise insights.
- [ ] Workout share image/export.
- [ ] Publish workout as a rich social post.
- [ ] Full transactional graph mutation RPCs.

## 4. Exercises and routines

- [x] Visible built-in and user exercise catalogue.
- [x] Custom exercise creation.
- [~] My Exercises list/create plus rename, weight-type edit and delete; muscle-group editing remains. `T`
- [x] Routine list/create/rename/delete. `T`
- [x] Routine exercise add/remove/reorder. `T`
- [x] Routine set templates add/edit/delete. `T`
- [x] Start workout from routine with full-copy or reps-only. `T`
- [ ] Offline routine cache and pending mutations.

## 5. Apple Health, Watch and location

- [~] Apple Health permission flow exists; dedicated settings/status screen remains.
- [x] Import HealthKit workout sessions and persist health metadata. `T`
- [x] Link/unlink an existing workout to Health data. `T`
- [x] Heart rate, calories and duration in imported/linked workout detail. Distance and route maps were removed on purpose: Progressa is strength only.
- [ ] Apple Watch workout draft transfer and pending-import flow.
- [x] WatchConnectivity companion target and workout recording (`ProgressaWatch`).
- [x] Route maps and GPS recording: removed on purpose, Progressa is strength only.

## 6. Social feed and posts

- [x] Following/recent/popular feed with offline cache. `T`
- [x] Create/edit/delete text posts. `T`
- [x] Visibility selection.
- [x] Like/unlike and own-like state. `T`
- [x] List/create/edit/delete post comments. `T`
- [x] Comment threads: parent rendering, reply composer (parent-linked) and comment likes. `T`
- [x] Feed and profile posts enrich author names/private avatars and render strength, cardio and non-fitness activity workout cards. `T`
- [x] Twitter-style post detail (post on top, comments below, reply composer) with a liker list. `T`
- [ ] Comment liker lists.
- [~] Workout post cards (strength, and old activity posts without a map) exist; dedicated friend snapshot viewer sheet remains.
- [x] Paged feed, profile posts, comments and people lists. `T`
- [x] Share a finished workout, with an optional photo in a private bucket. `T`
- [x] @handle mentions open the profile. `T`
- [ ] Repost/share workflow.
- [ ] Realtime feed/comment refresh.

## 7. People and profiles

- [x] User search and suggestions. `T`
- [x] Friends screen: incoming and sent requests, friends, invite by link. `T`
- [x] Block, mute, remove follower, and report a post, comment or person. `T`
- [x] Reports for admins: hide or dismiss.
- [x] Follow/request/unfollow state. `T`
- [x] Public profile summary and profile posts.
- [x] Followers/following lists with profile navigation. `T`
- [x] Private-avatar signed URL rendering in feed, search and profiles. `T`
- [x] Profile-photo choose, resize, upload, replace and remove. `T`
- [x] Edit name, handle, country, birthdate, height, sex, units and visibility.
- [ ] Avatar/profile live-backend and physical-device verification. `L D`

## 8. Statistics and plateaus

- [x] Strength overview and personal records. `T`
- [x] Cardio session overview: removed on purpose, Progressa is strength only.
- [~] Progress charts/date ranges and detailed exercise progression remain.
- [~] Split analytics remains less detailed than Flutter.
- [ ] Plateau detection pages, preferences and deep links.
- [ ] Pro gates matching Flutter entitlements.

## 9. Measurements

- [x] Measurement list/add/delete and metric/imperial conversion. `T`
- [~] Notes supported; full detail history, interactive charts, BMI and range UI remain.

## 10. Food and nutrition

- Removed from the native app on request (Food diary, food search, macro targets and their tests).
  Supplements stay (section 11). Local `food-<user>.json` caches on devices are left untouched.

## 11. Supplements

- [x] Supplement list and intake logging. `T`
- [x] Basic reminders using local notifications. `T`
- [~] Full detail/preferences/history UI remains.
- [ ] Export, deep-link reminder handling and server push parity.

## 12. Notifications and deep links

- [x] Notifications inbox, read state and follow-request handling. `T`
- [~] Pagination currently loads the latest 80; incremental paging remains.
- [~] Push permission, APNs token registration and device cleanup. `T`; delivery on a physical iPhone still has to be checked.
- [x] Notification preferences per kind: likes, comments, replies, mentions, followers, requests. `T`
- [ ] Plateau and supplement notification preferences.
- [~] Push routing to posts, profiles and reports; workouts and reminders remain. `T`
- [ ] App badge synchronization.

## 13. Settings and account

- [x] Profile/account settings and deletion.
- [x] Unit preference.
- [x] Profile visibility.
- [x] Persisted system/light/dark and seven Flutter accent presets with modern native UI. `T`
- [ ] Apple Health settings.
- [x] Notification settings. `T`
- [ ] Changelog screen.
- [ ] Data export controls.

## 14. Premium, referrals and ads

- [ ] StoreKit purchase/restore and entitlement synchronization.
- [ ] Upgrade page and Pro feature gates.
- [ ] Referral code, share link and invite rewards.
- [~] AdMob banners and consent for people without Pro, on four of the five Flutter placements (there is no separate Units screen). `T`; needs a consent message in AdMob, and a real ad still has to be seen on a physical iPhone. See `docs/progressa-ads.md`.

## 15. Reliability, privacy and release

- [x] Native backend configuration independent from Flutter.
- [x] Keychain session storage and protected workout cache.
- [x] Workout/session token refresh before expiry.
- [~] Offline read caches exist; complete sync queue/conflict handling remains.
- [ ] Realtime channel lifecycle and connectivity coordinator.
- [ ] Observability/crash reporting parity.
- [ ] Two-user RLS integration suite and live RLS migration deployment. `L`
- [ ] Complete UI test suite for critical journeys.
- [ ] Accessibility, localization and Dynamic Type audit.
- [ ] StoreKit/App Store privacy/metadata/screenshots/review notes.
- [ ] TestFlight smoke matrix and physical-device acceptance. `D`

## Current execution order

1. Finish profile avatars/posts/comments live contracts and tests.
2. Apple Health + Watch import/link flows.
3. Notifications inbox, push preferences and routing.
4. Complete supplements.
5. Complete stats/measurements/plateaus.
6. Premium/referrals/ads and remaining settings.
7. Offline sync/realtime hardening, UI automation and release gates.
