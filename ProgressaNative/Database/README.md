# Quantivita/Progressa shared database (merge, phase 3)

Apply `migrations/20261207_quantivita_shared_db.sql` to the **Progressa** Supabase project
as part of the Quantivita/Progressa merge (see `docs/progressa-integration.md` in the
monorepo root). Additive only: four new nullable columns on `workouts`
(`apple_health_workout_id`, `strava_activity_id`, `quantivita_account_id`, `notes`) plus
three new tables (`quantivita_accounts`, `health_daily_entries`, `quantivita_integrations`).
Nothing existing is altered or dropped. Test with `tests/quantivita_shared_db.sql` against
a disposable cluster (needs `create table if not exists auth.users(id uuid primary key);`
first if not using a full local Supabase stack). **Do not apply this to the live project
without a passing dry run and explicit user approval**, per the migration's governing
document.

# Quantivita/Progressa hard link (phase B)

`migrations/20261220_quantivita_hard_link.sql` applies after `20261207_quantivita_shared_db.sql`.
It keys every Quantivita table on `auth.users` (one identity for both apps), adds the tables
that replace the Quantivita server's JSON files, and read-only RLS policies. See §10 of
`docs/progressa-integration.md`. Test order on a disposable cluster:
`tests/base_schema_fixture.sql`, `tests/quantivita_hard_link_fixture.sql`, the 20261207
migration, `tests/quantivita_shared_db.sql`, `tests/quantivita_hard_link_seed_v1.sql`, the
20261220 migration, `tests/quantivita_hard_link.sql`, then (phase C)
`migrations/20261221_quantivita_identity_merge.sql` and `tests/quantivita_identity_merge.sql`
(the merge carries Quantivita's own rows to the target user, see §10.9). Last:
`migrations/20261230_progressa_plan_merge.sql` and `tests/progressa_plan_merge.sql` (joins the plan
libraries of both users, see §10.13). Then `migrations/20261231_progressa_profiles_private.sql` (a full profile is for its owner only; others read
`public_profiles`; applied to production on 2026-12-30), then `migrations/20261231_progressa_delete_user.sql` and
`tests/progressa_delete_user.sql` (deletes a user with everything that is theirs, for "Delete
account" in Progressa; apply it before the server version that calls it). Then
`tests/progressa_pro_subscriptions_fixture.sql` (the live subscriptions table, test clusters only),
`migrations/20270101_progressa_pro_subscriptions.sql` and `tests/progressa_pro_subscriptions.sql`,
see below. **Not for the live project without the
§10.5 approval gate.**

# Social

`migrations/20270102_progressa_social.sql` is the base of friends, the feed and notifications
(applied to production on 2026-12-30; change the database further with a new file). It needs
`20261231_progressa_profiles_private.sql` (on the live project since 2026-12-30). It deletes no row
and changes no privacy setting.

- One set of rules (`social.can_view_post`, `social.can_view_profile`, `social.hidden_user`) decides
  what everyone sees. The row policies, the functions of the old app (1.6.2, same signatures) and the
  new `social_*` functions all use it. Schema `social` is not exposed by the API.
- A public post of a private account is for its followers. `friends` means both follow each other.
- A block works both ways and ends the following; the other person cannot see that it happened.
- Reports go to the people in `public.admins`. Hiding a user hides everything of theirs.
- New accounts are private. Under 16 is also private when the birth date is filled in later.
- Push: the server claims notifications with `progressa_claim_pushes`. The trigger that sent every
  notification to the old Supabase project is gone. Tokens are in `social.push_tokens`;
  `push_devices` and `push_tokens` hold Firebase tokens of the old app and are not used.
- Photos are in the private bucket `post-photos`, as `<user id>/<name>.jpg`.

**Known effects.** Posts that were set to `private` or `friends` disappear for followers who could
read them by mistake, and public posts of private accounts for everyone who does not follow them.
Nobody can read posts, workouts or avatars without signing in.

**Test** on a disposable cluster whose superuser is not called `postgres`, as on Supabase:

```sh
docker run -d --rm --name progressa-social-test -e POSTGRES_USER=supabase_admin -e POSTGRES_PASSWORD=x postgres:16-alpine
for f in tests/progressa_social_fixture.sql migrations/20270102_progressa_social.sql tests/progressa_social.sql; do
  docker exec -i progressa-social-test psql -U supabase_admin -v ON_ERROR_STOP=1 -q < "$f" || break
done
docker stop progressa-social-test
```

**Dry run** on the live project. It runs the whole migration and seven checks, then rolls back. It
locks the social tables for as long as it takes, so choose a quiet moment. Every check prints what to
expect. Connect as `supabase_admin`, because the files (`storage.objects`) belong to another role:

```sh
tests/progressa_social_dry_run.sh | psql "$DATABASE_URL"
```

**Order of release:** migration, server, app. The server without the migration only logs an error;
the current apps keep working after the migration.

## Privacy and safety

`migrations/20270103_progressa_social_safety.sql` builds on it, with the same signatures:

- Heart rate, calories, place and route of a shared workout are for its author only. The fields stay,
  empty for others. The stored copy (`post_workout_shares.snapshot`, `posts.rich_delta`) has none of
  it: old copies are cleaned once, new ones by a trigger.
- A photo in `post-photos` that no post uses is deleted by the server through the storage API
  (`src/progressa-cleanup.js`, every ten minutes) once it is older than `social.unused_photo_wait()`,
  one hour. A photo that is being deleted can no longer be used in a post.
- The country is shown only to who may open the profile.
- After a decision the author gets a notification with the reason and can ask once to look again
  (`social_appeal`); that opens the report again. Who reported hears that it was handled. Nobody
  hears who reported.
- Handled reports, with their copy of the text, are deleted after `social.report_retention()`, one
  year. Change that one function to change the period.
- Text with a word from `social.blocked_words` is refused in posts, comments, shared workouts and
  names. Whole words, without accents and capitals. What was there before stays. Change the list as
  `supabase_admin`:

```sql
insert into social.blocked_words (word, language) values ('word or phrase', 'en');
delete from social.blocked_words where word = 'word or phrase';
```

`migrations/20270104_progressa_old_push_tokens.sql` deletes the Firebase tokens of the old app for
good. The tables stay, empty, so app 1.6.2 gets no error. It is separate because it needs its own yes.

**Test**, on the same kind of cluster:

```sh
for f in tests/progressa_social_fixture.sql migrations/20270102_progressa_social.sql \
  tests/progressa_social_safety_before.sql migrations/20270103_progressa_social_safety.sql tests/progressa_social_safety.sql \
  migrations/20270104_progressa_old_push_tokens.sql tests/progressa_old_push_tokens.sql; do
  docker exec -i progressa-social-test psql -U supabase_admin -v ON_ERROR_STOP=1 -q < "$f" || break
done
```

`tests/progressa_social.sql` also passes after both migrations of the social part.

**Dry run** on the live project, as `supabase_admin`; it ends in a rollback and prints numbers only:

```sh
tests/progressa_social_safety_dry_run.sh | psql "$DATABASE_URL"
```

**Order of release:** migration, server, app.

# Progressa Pro

`migrations/20270101_progressa_pro_subscriptions.sql` applies after `20261231_progressa_delete_user.sql`
and before the server version with `/api/progressa/subscription`. It changes no existing row:

- users can read their own row in `subscriptions` but no longer write it, and the functions that
  give, extend or end Pro are for `service_role` only;
- `v_subscription_effective` shows a user their own row only, and can no longer be written to;
- `progressa_apple_subscriptions` (server only) keeps the newest facts Apple signed per purchase;
- `progressa_apply_apple_subscription` works out the `subscriptions` row from those and a manual
  grant, access lasting until the later of the two; `progressa_subscription` answers the app.

A manual grant is `manual_pro_until`, or the running period of a row whose provider is not `apple`.
To take a grant back, clear `manual_pro_until` too, or it returns when an Apple subscription ends.

**Dry run** on the live project: replace the last `commit;` by the lines below, so nothing stays.
The two results before and after must be equal, and the last query must return no rows.

```sql
-- Before the migration, and again here: who has Pro, and until when.
select user_id, provider, current_period_end, manual_pro_until from public.subscriptions
  where effective_tier(user_id) = 'pro' order by user_id;
-- An Apple period on top of each running grant: access must not get shorter.
select s.user_id, s.current_period_end as was, x->>'result' as result, x->'subscription' as shown
  from public.subscriptions s, lateral public.progressa_apply_apple_subscription(s.user_id, jsonb_build_object(
    'originalTransactionId', 'dry-run-' || s.user_id, 'transactionId', 'dry-run', 'productId', 'progressa_pro_monthly_billing',
    'billingPeriod', 'monthly', 'environment', 'Sandbox', 'purchasedAt', now(), 'expiresAt', now() + interval '1 day', 'signedAt', now())) x
  where effective_tier(s.user_id) = 'pro';
-- Must be empty: write policies, and tier functions that users can still run.
select policyname from pg_policies where tablename = 'subscriptions' and cmd <> 'SELECT'
union all select p.oid::regprocedure::text from pg_proc p
  where p.pronamespace = 'public'::regnamespace and p.prosecdef and p.prorettype <> 'trigger'::regtype
    and p.prosrc ~* '(update|insert into)\s+(public\.)?subscriptions' and has_function_privilege('authenticated', p.oid, 'execute');
rollback;
```

# Workout sessions and sequences

Apply `migrations/20261102_workout_sessions.sql` to the **Progressa** Supabase project before installing this feature build. It uses the existing nullable `start_time`/`end_time` columns and adds sequence metadata. Historical workouts keep both times unknown, so they do not become active. New manual workouts start immediately; Health imports store their recorded start and end. The unique partial index permits one active workout per account. Existing table RLS remains in force; the sequence RPC is security-invoker and checks ownership explicitly.

The sequence RPC creates all exercise blocks and order rows in one transaction. It does not create sets or count planned work as completed. A failure rolls everything back.

## Local database checks

Use a disposable PostgreSQL cluster, never production, for `tests/base_schema_fixture.sql`. This fixture represents the subset of the existing schema used here, and supplies a test `auth.uid()`. Apply the fixture, then the migration, then `tests/workout_sessions.sql` using `psql -v ON_ERROR_STOP=1`. The checks cover ordering, rounds, rollback, foreign-account access, invalid times and the one-active-workout constraint. Live schema/RLS compatibility must also be checked before rollout.

## App and signing

The new WidgetKit target is `ProgressaLiveActivity`, bundle ID `com.bryandijkh.progressa.liveactivity`. Register that identifier and provision its App Store profile through the existing signing bootstrap flow. The TestFlight workflow now passes extension identifiers to Match and supplies a separate export profile per target. The release requires the migration and the extension signing profile.

The app and extension currently use 2.1.0. Bump both Info.plist versions together when preparing the feature release. Fastlane updates build numbers for the project.

## Preview and verification

Xcode previews in `ProgressaLiveActivity.swift` cover the Lock Screen and expanded Dynamic Island. In a Debug build, launch the app with `--workout-preview` for a sample workout without an account or backend; this mode is read-only and excluded from Release builds. Normal logging starts/updates/ends Live Activities locally, and refreshes server state on return to the foreground. There is no cross-device push synchronization while the app is suspended. Verify Lock Screen, compact/minimal/expanded Island, Dynamic Type, disabled Live Activities and finish/delete/sign-out on a real device before distribution.
