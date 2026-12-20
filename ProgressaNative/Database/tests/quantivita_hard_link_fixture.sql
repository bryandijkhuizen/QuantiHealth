-- Extra live-schema pieces the hard-link migration touches, on top of base_schema_fixture.sql.
-- Disposable clusters only. Mirrors the Supabase shapes the migration relies on.
create table if not exists auth.users(id uuid primary key);
alter table auth.users add column if not exists raw_app_meta_data jsonb;
create table if not exists auth.identities(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null,
  provider_id text not null,
  identity_data jsonb not null default '{}'::jsonb
);
do $$ begin if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;
do $$ begin if not exists(select 1 from pg_roles where rolname='anon') then create role anon; end if; end $$;
-- Like Supabase: every new public function and table is granted to the API roles by default.
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter table workouts add column if not exists title text;
alter table workouts add column if not exists source text default 'manual';
alter table workouts add column if not exists start_time timestamptz;
alter table workouts add column if not exists end_time timestamptz;
