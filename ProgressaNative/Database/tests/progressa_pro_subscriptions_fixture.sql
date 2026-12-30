-- The live subscriptions table with its policies and functions, as far as
-- 20270101_progressa_pro_subscriptions.sql touches them. Their real definitions are not in this
-- repository; the bodies are stand-ins. Disposable clusters only.
create table profiles(user_id uuid primary key references auth.users(id) on delete cascade, tier text not null default 'free');
create table subscriptions(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  tier text not null default 'free' check (tier in ('free', 'pro')),
  status text not null default 'active',
  provider text not null default 'manual' check (provider in ('manual', 'apple')),
  billing_period text check (billing_period in ('monthly', 'yearly')),
  current_period_start timestamptz, current_period_end timestamptz,
  cancel_at_period_end boolean not null default false, canceled_at timestamptz, ended_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  stripe_customer_id text, stripe_subscription_id text, stripe_price_id text,
  manual_pro_until timestamptz, manual_pro_months_total integer not null default 0, manual_pro_source text,
  apple_product_id text, apple_original_transaction_id text
);
alter table subscriptions enable row level security;
create policy subscriptions_select_own on subscriptions for select to authenticated using (user_id = auth.uid());
create policy subscriptions_update_own on subscriptions for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create view v_subscription_effective as select s.*, greatest(s.current_period_end, s.manual_pro_until) as effective_pro_until from subscriptions s;
grant all on subscriptions, v_subscription_effective to anon, authenticated, service_role;

create function effective_tier(p_user_id uuid) returns text language sql stable security definer set search_path = public as $$
  select case when exists (select 1 from subscriptions where user_id = p_user_id and tier = 'pro'
    and status in ('active', 'trialing', 'past_due') and now() < current_period_end) then 'pro' else 'free' end $$;
create function handle_new_user_create_profile_and_sub() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into profiles(user_id) values (new.id);
  insert into subscriptions(user_id, tier, status, provider) values (new.id, 'free', 'active', 'manual');
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function handle_new_user_create_profile_and_sub();
create function trg_sync_profile_tier() returns trigger language plpgsql security definer set search_path = public as $$
begin update profiles set tier = new.tier where user_id = new.user_id; return new; end $$;
create trigger sync_profile_tier after insert or update on subscriptions for each row execute function trg_sync_profile_tier();

create function activate_pro(p_user_id uuid) returns void language sql security definer set search_path = public as $$
  update subscriptions set tier = 'pro', current_period_end = now() + interval '1 year' where user_id = p_user_id $$;
create function activate_pro(p_user_id uuid, p_period text) returns void language sql security definer set search_path = public as $$ select activate_pro(p_user_id) $$;
create function admin_activate_pro(p_user_id uuid) returns void language sql security definer set search_path = public as $$ select activate_pro(p_user_id) $$;
create function extend_subscription_months(p_user_id uuid, p_months integer) returns void language sql security definer set search_path = public as $$ select activate_pro(p_user_id) $$;
create function grant_manual_pro_months(p_user_id uuid, p_months integer, p_source text default 'manual') returns void language sql security definer set search_path = public as $$
  update subscriptions set tier = 'pro', status = 'active', provider = 'manual', manual_pro_source = p_source,
    manual_pro_until = greatest(now(), manual_pro_until) + make_interval(months => p_months),
    current_period_end = greatest(now(), manual_pro_until) + make_interval(months => p_months) where user_id = p_user_id $$;
create function force_reward_referral_and_grant_pro(p_code text) returns void language sql security definer set search_path = public as $$ select 1 $$;
create function schedule_downgrade() returns void language sql security definer set search_path = public as $$ select 1 $$;
create function process_subscription_expirations() returns integer language sql security definer set search_path = public as $$ select 0 $$;
