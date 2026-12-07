begin;
-- Quantivita/Progressa shared-DB merge, phase 3 (additive only, see docs/progressa-integration.md).
-- Quantivita account ids are derived Apple-subject hashes (qv_<hex>), not auth.users rows;
-- per the identity decision an account must link Progressa before it gets a row here.
-- quantivita_workout_id is the migration's idempotency key: today's Quantivita JSON
-- workout.id, which exists for every Health-originated workout regardless of whether a
-- HealthKit UUID or Strava activity id is separately known. apple_health_workout_id /
-- strava_activity_id are populated when Phase 5's write path has that specific id.
alter table public.workouts
  add column apple_health_workout_id uuid,
  add column strava_activity_id text,
  add column quantivita_account_id text,
  add column quantivita_workout_id text,
  add column notes text;

create unique index workouts_apple_health_workout_id_idx
  on public.workouts (apple_health_workout_id) where apple_health_workout_id is not null;
create unique index workouts_strava_activity_id_idx
  on public.workouts (strava_activity_id) where strava_activity_id is not null;
create index workouts_quantivita_account_id_idx
  on public.workouts (quantivita_account_id) where quantivita_account_id is not null;
create unique index workouts_quantivita_account_workout_idx
  on public.workouts (quantivita_account_id, quantivita_workout_id) where quantivita_workout_id is not null;

-- Links a Quantivita account to the Progressa auth.users row it has linked. Unlinked
-- accounts have no row; linking is required before the shared-DB workout experience applies.
create table public.quantivita_accounts (
  id text primary key,
  progressa_user_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.quantivita_accounts enable row level security;
create index quantivita_accounts_progressa_user_id_idx
  on public.quantivita_accounts (progressa_user_id) where progressa_user_id is not null;

-- Daily HealthKit aggregates (Quantivita's Health domain). Written only by the Quantivita
-- backend via its service-role key; no anon/authenticated policy is granted here on purpose.
create table public.health_daily_entries (
  quantivita_account_id text not null references public.quantivita_accounts(id) on delete cascade,
  date date not null,
  steps integer,
  active_energy_kcal numeric,
  basal_energy_kcal numeric,
  dietary_energy_kcal numeric,
  resting_heart_bpm numeric,
  max_heart_bpm numeric,
  hrv_ms numeric,
  respiratory_rate numeric,
  oxygen_saturation numeric,
  vo2_max numeric,
  body_mass_kg numeric,
  sleep_minutes numeric,
  wrist_temperature_c numeric,
  body_temperature_c numeric,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (quantivita_account_id, date)
);
alter table public.health_daily_entries enable row level security;

-- Third-party integration tokens for a Quantivita account (Strava, etc). Tokens stay
-- app-level-encrypted (see encryptSecret() in server.js); RLS is not relied on for secrecy.
create table public.quantivita_integrations (
  quantivita_account_id text not null references public.quantivita_accounts(id) on delete cascade,
  provider text not null,
  access_token_encrypted text,
  refresh_token_encrypted text,
  expires_at timestamptz,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (quantivita_account_id, provider)
);
alter table public.quantivita_integrations enable row level security;
commit;
