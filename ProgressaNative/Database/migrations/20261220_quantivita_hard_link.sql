begin;
-- Quantivita/Progressa hard link, phase B (see docs/progressa-integration.md §10).
-- Applies on top of 20261207_quantivita_shared_db.sql. One identity: every Quantivita row is
-- owned by an auth.users row (user_id), exactly like Progressa's own tables. The legacy
-- Quantivita account id (qv_<sha256(apple sub)[0..24]> or a device id) survives only as a
-- lookup key in quantivita_accounts for the one-time migration and the transition period.
-- Writes go through the Quantivita server (service role); users may only read their own rows.

-- Lenient numeric read from a schemaless jsonb payload: first key that holds a number (or a
-- numeric string) wins; anything else is null instead of an error. Immutable so generated
-- columns can use it.
create function public.qv_jsonb_numeric(payload jsonb, variadic keys text[])
returns numeric language sql immutable parallel safe set search_path = '' as $$
  select v from (
    select case
      when jsonb_typeof(payload -> k) = 'number' then (payload ->> k)::numeric
      when jsonb_typeof(payload -> k) = 'string' and (payload ->> k) ~ '^-?[0-9]+(\.[0-9]+)?$'
        then (payload ->> k)::numeric
    end as v, ord
    from unnest(keys) with ordinality as t(k, ord)
  ) s where v is not null order by ord limit 1
$$;

-- 1. Accounts: the legacy Quantivita id now always belongs to a user.
alter table public.quantivita_accounts rename column progressa_user_id to user_id;
-- Unlinked accounts (no user) are not carried over: under the hard link they are migrated
-- from their JSON file at first sign-in. Their v1 health/integration rows (if any) are
-- dropped with them below, after the linked accounts' rows have been copied.
alter table public.quantivita_accounts
  drop constraint quantivita_accounts_progressa_user_id_fkey,
  add constraint quantivita_accounts_user_id_fkey
    foreign key (user_id) references auth.users(id) on delete cascade,
  add column legacy_token_hash text,
  add column apple_linked boolean not null default false,
  add column migrated_at timestamptz;
alter index public.quantivita_accounts_progressa_user_id_idx rename to quantivita_accounts_user_id_idx;
create policy quantivita_accounts_select_own on public.quantivita_accounts
  for select to authenticated using (user_id = (select auth.uid()));

-- 2. Workouts: key Quantivita-originated rows on the owner, not the legacy account id.
drop index public.workouts_quantivita_account_workout_idx;
drop index public.workouts_quantivita_account_id_idx;
alter table public.workouts drop column quantivita_account_id;
create unique index workouts_user_quantivita_workout_idx
  on public.workouts (user_id, quantivita_workout_id) where quantivita_workout_id is not null;

-- Full Quantivita workout payload (splits, laps, Strava metrics, ...) and the large sample
-- arrays, kept out of `workouts` so Progressa's own workout queries stay small.
create table public.quantivita_workout_details (
  workout_id uuid primary key references public.workouts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  payload jsonb not null default '{}'::jsonb,
  telemetry jsonb,
  health_received_at timestamptz,
  updated_at timestamptz not null default now(),
  -- First-insert order. The server's document keeps workouts with the same start time in
  -- arrival order, and duplicate grouping depends on it; updates never change seq.
  seq bigint generated always as identity
);
create index quantivita_workout_details_user_id_idx on public.quantivita_workout_details (user_id);
alter table public.quantivita_workout_details enable row level security;
create policy quantivita_workout_details_select_own on public.quantivita_workout_details
  for select to authenticated using (user_id = (select auth.uid()));

-- Tombstones for workouts deleted in Apple Health (healthkit-sync.js), so re-ingest skips them.
create table public.quantivita_deleted_workouts (
  user_id uuid not null references auth.users(id) on delete cascade,
  quantivita_workout_id text not null,
  deleted_at timestamptz not null default now(),
  primary key (user_id, quantivita_workout_id)
);
alter table public.quantivita_deleted_workouts enable row level security;
create policy quantivita_deleted_workouts_select_own on public.quantivita_deleted_workouts
  for select to authenticated using (user_id = (select auth.uid()));

-- Merge Lab combinations (workout-merges.js). Undo is a soft delete.
create table public.quantivita_workout_merges (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  source_workout_ids text[] not null
    check (cardinality(source_workout_ids) between 2 and 100),
  strategy text not null check (strategy in ('concatenate', 'time_only', 'duplicate')),
  created_at timestamptz not null default now(),
  undone_at timestamptz
);
create index quantivita_workout_merges_user_id_idx on public.quantivita_workout_merges (user_id);
alter table public.quantivita_workout_merges enable row level security;
create policy quantivita_workout_merges_select_own on public.quantivita_workout_merges
  for select to authenticated using (user_id = (select auth.uid()));

-- 3. Daily health: the app payload is schemaless, so `data` is the source of truth and the
-- typed columns are generated from it (readable by SQL and by Progressa, never out of sync).
alter table public.health_daily_entries rename to health_daily_entries_v1;
alter table public.health_daily_entries_v1 rename constraint health_daily_entries_pkey to health_daily_entries_v1_pkey;
create table public.health_daily_entries (
  user_id uuid not null references auth.users(id) on delete cascade,
  date date not null,
  data jsonb not null default '{}'::jsonb,
  steps integer generated always as (round(public.qv_jsonb_numeric(data, 'steps'))::integer) stored,
  active_energy_kcal numeric generated always as (public.qv_jsonb_numeric(data, 'activeEnergyKcal')) stored,
  basal_energy_kcal numeric generated always as (public.qv_jsonb_numeric(data, 'basalEnergyKcal')) stored,
  dietary_energy_kcal numeric generated always as (public.qv_jsonb_numeric(data, 'dietaryEnergyKcal')) stored,
  resting_heart_bpm numeric generated always as (public.qv_jsonb_numeric(data, 'restingHeartBpm', 'restingHeartRate')) stored,
  max_heart_bpm numeric generated always as (public.qv_jsonb_numeric(data, 'maxHeartBpm')) stored,
  hrv_ms numeric generated always as (public.qv_jsonb_numeric(data, 'hrvMs', 'hrv')) stored,
  respiratory_rate numeric generated always as (public.qv_jsonb_numeric(data, 'respiratoryRate')) stored,
  oxygen_saturation numeric generated always as (public.qv_jsonb_numeric(data, 'oxygenSaturation')) stored,
  vo2_max numeric generated always as (public.qv_jsonb_numeric(data, 'vo2Max', 'vo2max', 'vo2MaxMlKgMin')) stored,
  body_mass_kg numeric generated always as (public.qv_jsonb_numeric(data, 'bodyMassKg')) stored,
  sleep_minutes numeric generated always as (public.qv_jsonb_numeric(data, 'sleepMinutes')) stored,
  wrist_temperature_c numeric generated always as (public.qv_jsonb_numeric(data, 'wristTemperatureC')) stored,
  body_temperature_c numeric generated always as (public.qv_jsonb_numeric(data, 'bodyTemperatureC')) stored,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, date)
);
insert into public.health_daily_entries (user_id, date, data, created_at, updated_at)
select a.user_id, d.date, jsonb_strip_nulls(jsonb_build_object(
    'steps', d.steps, 'activeEnergyKcal', d.active_energy_kcal,
    'basalEnergyKcal', d.basal_energy_kcal, 'dietaryEnergyKcal', d.dietary_energy_kcal,
    'restingHeartBpm', d.resting_heart_bpm, 'maxHeartBpm', d.max_heart_bpm,
    'hrvMs', d.hrv_ms, 'respiratoryRate', d.respiratory_rate,
    'oxygenSaturation', d.oxygen_saturation, 'vo2Max', d.vo2_max,
    'bodyMassKg', d.body_mass_kg, 'sleepMinutes', d.sleep_minutes,
    'wristTemperatureC', d.wrist_temperature_c, 'bodyTemperatureC', d.body_temperature_c)),
  d.created_at, d.updated_at
from public.health_daily_entries_v1 d
join public.quantivita_accounts a on a.id = d.quantivita_account_id
where a.user_id is not null
on conflict (user_id, date) do update set data = public.health_daily_entries.data || excluded.data;
drop table public.health_daily_entries_v1;
alter table public.health_daily_entries enable row level security;
create policy health_daily_entries_select_own on public.health_daily_entries
  for select to authenticated using (user_id = (select auth.uid()));

-- Per-user Quantivita state that used to sit at the top of <account>.json and in
-- <account>.settings.json.
create table public.quantivita_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  profile jsonb not null default '{}'::jsonb,
  settings jsonb not null default '{}'::jsonb,
  app_integrations jsonb not null default '{}'::jsonb,
  last_health_sync_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.quantivita_profiles enable row level security;
create policy quantivita_profiles_select_own on public.quantivita_profiles
  for select to authenticated using (user_id = (select auth.uid()));

-- 4. Integrations: re-keyed on the user. Tokens stay app-level encrypted; no select policy,
-- so only the service role ever reads them. `cache` holds provider data such as the Strava
-- athlete profile (6h TTL), separate from `metadata` which the token writer owns.
alter table public.quantivita_integrations rename to quantivita_integrations_v1;
alter table public.quantivita_integrations_v1 rename constraint quantivita_integrations_pkey to quantivita_integrations_v1_pkey;
create table public.quantivita_integrations (
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null,
  access_token_encrypted text,
  refresh_token_encrypted text,
  expires_at timestamptz,
  metadata jsonb not null default '{}'::jsonb,
  cache jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, provider)
);
insert into public.quantivita_integrations (user_id, provider, access_token_encrypted,
  refresh_token_encrypted, expires_at, metadata, created_at, updated_at)
select distinct on (a.user_id, i.provider) a.user_id, i.provider, i.access_token_encrypted,
  i.refresh_token_encrypted, i.expires_at, i.metadata, i.created_at, i.updated_at
from public.quantivita_integrations_v1 i
join public.quantivita_accounts a on a.id = i.quantivita_account_id
where a.user_id is not null
order by a.user_id, i.provider, i.updated_at desc;
drop table public.quantivita_integrations_v1;
alter table public.quantivita_integrations enable row level security;

-- Strava enrichment (strava-enrichment.js): match state per Health workout, plus the
-- fetched activity cache (detail/streams/computed).
create table public.quantivita_strava_links (
  user_id uuid not null references auth.users(id) on delete cascade,
  quantivita_workout_id text not null,
  status text not null check (status in ('matched', 'unmatched')),
  strava_activity_id text,
  matched_by text,
  attempts integer not null default 0,
  last_attempt_at timestamptz,
  primary key (user_id, quantivita_workout_id)
);
alter table public.quantivita_strava_links enable row level security;
create policy quantivita_strava_links_select_own on public.quantivita_strava_links
  for select to authenticated using (user_id = (select auth.uid()));

create table public.quantivita_strava_activities (
  user_id uuid not null references auth.users(id) on delete cascade,
  strava_activity_id text not null,
  detail jsonb,
  streams jsonb,
  computed jsonb,
  fetched_at timestamptz not null default now(),
  primary key (user_id, strava_activity_id)
);
alter table public.quantivita_strava_activities enable row level security;
create policy quantivita_strava_activities_select_own on public.quantivita_strava_activities
  for select to authenticated using (user_id = (select auth.uid()));

-- 5. Training plan library (training-plans.js). Stored as one document per user, as today;
-- `revision` mirrors library.revision so writers can update with `where revision = $old`
-- instead of the in-process planLocks.
create table public.quantivita_plan_libraries (
  user_id uuid primary key references auth.users(id) on delete cascade,
  revision integer not null default 0,
  library jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.quantivita_plan_libraries enable row level security;
create policy quantivita_plan_libraries_select_own on public.quantivita_plan_libraries
  for select to authenticated using (user_id = (select auth.uid()));

-- 6. MCP OAuth state that is in memory today (lost on restart). Service role only.
create table public.quantivita_oauth_clients (
  client_id text primary key,
  redirect_uris text[] not null default '{}',
  name text,
  created_at timestamptz not null default now()
);
alter table public.quantivita_oauth_clients enable row level security;

create table public.quantivita_oauth_codes (
  code_hash text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  client_id text not null,
  redirect_uri text not null,
  code_challenge text,
  code_challenge_method text,
  expires_at timestamptz not null
);
create index quantivita_oauth_codes_expires_at_idx on public.quantivita_oauth_codes (expires_at);
alter table public.quantivita_oauth_codes enable row level security;

-- 7. Every remaining account now has an owner.
delete from public.quantivita_accounts where user_id is null;
alter table public.quantivita_accounts alter column user_id set not null;

-- 8. Migration helper: legacy Quantivita account id for every Apple identity in Supabase.
-- Both apps share Apple team 85RT3VH5D8, so the Apple `sub` is the same in both; this is the
-- same hash as accountIdForAppleSubject() in services/quantivita-mcp/server/src/server.js.
create function public.quantivita_apple_account_map()
returns table (quantivita_account_id text, user_id uuid)
language sql stable security definer set search_path = '' as $$
  select distinct
    'qv_' || left(encode(sha256(convert_to(s.sub, 'UTF8')), 'hex'), 24),
    i.user_id
  from auth.identities i
  cross join lateral (select coalesce(i.identity_data ->> 'sub', i.provider_id) as sub) s
  where i.provider = 'apple' and s.sub is not null
$$;
revoke all on function public.quantivita_apple_account_map() from public;
-- Supabase's default privileges grant execute on every new public function to anon and
-- authenticated; revoking from public alone leaves those grants in place.
do $$ declare r text; begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on function public.quantivita_apple_account_map() from %I', r);
    end if;
  end loop;
end $$;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.quantivita_apple_account_map() to service_role;
  end if;
end $$;
commit;
