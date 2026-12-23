-- Vitaplate nutrition for the Quantivita server (services/quantivita-mcp).
-- The iPhone is the source of truth: Vitaplate uploads the plan it uses and the food it
-- logged, and an assistant can add a plan proposal over MCP that the person answers in the
-- app. Written by the server with the service role only; a signed-in user may read their own.
-- Additive: no existing table changes. The names start with quantivita_ on purpose: the
-- identity merge (20261221) carries tables with that prefix along with the user.

begin;

-- Plan state: the plan the app reports, the floor it calculated, and plan proposals.
create table public.quantivita_vitaplate_nutrition (
  user_id uuid primary key references auth.users(id) on delete cascade,
  revision integer not null default 0,
  document jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.quantivita_vitaplate_nutrition enable row level security;
create policy quantivita_vitaplate_nutrition_select_own on public.quantivita_vitaplate_nutrition
  for select to authenticated using (user_id = (select auth.uid()));

-- Logged food, one row per day. `entries` holds what the app logged; the totals are
-- written with it so a range can be read without unpacking every entry.
create table public.quantivita_vitaplate_food_days (
  user_id uuid not null references auth.users(id) on delete cascade,
  date date not null,
  entries jsonb not null default '[]'::jsonb,
  kcal numeric not null default 0 check (kcal >= 0),
  protein_g numeric not null default 0 check (protein_g >= 0),
  carbs_g numeric not null default 0 check (carbs_g >= 0),
  fat_g numeric not null default 0 check (fat_g >= 0),
  updated_at timestamptz not null default now(),
  primary key (user_id, date)
);
alter table public.quantivita_vitaplate_food_days enable row level security;
create policy quantivita_vitaplate_food_days_select_own on public.quantivita_vitaplate_food_days
  for select to authenticated using (user_id = (select auth.uid()));

commit;
