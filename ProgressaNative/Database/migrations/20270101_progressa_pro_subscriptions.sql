begin;
-- Progressa Pro through the App Store.
--
-- 1. Nobody can give themselves Pro any more: users only read their own subscription, and the
--    functions that change a tier are for the server (service_role) alone.
-- 2. What Apple says is kept per Apple subscription in progressa_apple_subscriptions. The row in
--    subscriptions, which both apps and effective_tier() read, is worked out from that together with a
--    manual grant: access lasts until the later of the two, so neither can shorten the other.
--
-- No existing row is changed here.

do $$ begin
  if to_regclass('public.subscriptions') is null then
    raise exception 'progressa pro: table public.subscriptions does not exist';
  end if;
  if exists (select 1 from public.subscriptions where apple_original_transaction_id is not null
             group by apple_original_transaction_id having count(*) > 1) then
    raise exception 'progressa pro: the same Apple purchase (apple_original_transaction_id) is on more than one subscription; decide who owns it first';
  end if;
end $$;

create unique index subscriptions_apple_original_transaction_key
  on public.subscriptions(apple_original_transaction_id) where apple_original_transaction_id is not null;

alter table public.subscriptions enable row level security;
drop policy if exists subscriptions_update_own on public.subscriptions;

do $$
declare
  r text;
  f record;
begin
  -- Without these a leftover write policy has no effect either. Triggers and the server are not affected.
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke insert, update, delete, truncate on public.subscriptions from %I', r);
    end if;
  end loop;

  -- This view ran as its owner, past the row rules: anyone could read and change every subscription.
  if to_regclass('public.v_subscription_effective') is not null then
    alter view public.v_subscription_effective set (security_invoker = true);
    revoke all on public.v_subscription_effective from public;
    foreach r in array array['anon', 'authenticated'] loop
      if exists (select 1 from pg_roles where rolname = r) then
        execute format('revoke all on public.v_subscription_effective from %I', r);
      end if;
    end loop;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then
      grant select on public.v_subscription_effective to authenticated;
    end if;
  end if;

  for f in
    select p.oid, p.oid::regprocedure::text as signature
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind in ('f', 'p') and p.proname in (
      'activate_pro', 'admin_activate_pro', 'extend_subscription_months', 'grant_manual_pro_months',
      'force_reward_referral_and_grant_pro', 'force_reward_referral_and_grant_pro_by_referral_id',
      'schedule_downgrade', 'undo_downgrade', 'unschedule_downgrade', 'process_subscription_expirations')
  loop
    execute format('revoke all on routine %s from public', f.signature);
    foreach r in array array['anon', 'authenticated'] loop
      if exists (select 1 from pg_roles where rolname = r) then
        execute format('revoke all on routine %s from %I', f.signature, r);
        -- A revoke by a role that did not give the grant only warns, so check the outcome.
        if has_function_privilege(r, f.oid, 'execute') then
          raise exception 'progressa pro: % can still run %; apply this as the owner of that function', r, f.signature;
        end if;
      end if;
    end loop;
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on routine %s to service_role', f.signature);
    end if;
    raise notice 'progressa pro: % is now for the server only', f.signature;
  end loop;
end $$;

-- One row per Apple subscription (original transaction), with the newest thing Apple signed about it.
create table public.progressa_apple_subscriptions(
  original_transaction_id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  environment text check (environment in ('Production', 'Sandbox')),
  transaction_id text,
  product_id text,
  billing_period text check (billing_period in ('monthly', 'yearly')),
  purchased_at timestamptz,
  expires_at timestamptz,
  revoked_at timestamptz,
  signed_at timestamptz,          -- signedDate of the transaction above
  will_renew boolean,             -- null: Apple has not told us yet
  grace_until timestamptz,
  renewal_signed_at timestamptz,  -- signedDate of the renewal info above
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index progressa_apple_subscriptions_user_idx on public.progressa_apple_subscriptions(user_id);
alter table public.progressa_apple_subscriptions enable row level security; -- no policies: server only

-- The Apple subscription that counts for a user: a running one first, a real one before a test one.
create function public.progressa_current_apple_subscription(p_user_id uuid)
returns table(original_transaction_id text, product_id text, billing_period text, purchased_at timestamptz, expires_at timestamptz,
  access_until timestamptz, will_renew boolean, renewal_signed_at timestamptz)
language sql stable set search_path = '' as $$
  select s.original_transaction_id, s.product_id, s.billing_period, s.purchased_at, s.expires_at, a.access_until, s.will_renew, s.renewal_signed_at
  from public.progressa_apple_subscriptions s
  cross join lateral (select case when s.revoked_at is not null then least(s.revoked_at, now())
                                  else greatest(s.expires_at, s.grace_until) end as access_until) a
  where s.user_id = p_user_id and s.transaction_id is not null
  order by a.access_until > now() desc, s.environment = 'Production' desc, a.access_until desc
  limit 1
$$;

-- What GET /api/progressa/subscription answers. Pro follows the rule of effective_tier().
create function public.progressa_subscription(p_user_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s public.subscriptions%rowtype;
  a record;
  apple_runs boolean;
begin
  select * into s from public.subscriptions where user_id = p_user_id;
  if not found or (s.tier = 'pro' and s.status in ('active', 'trialing', 'past_due') and now() < s.current_period_end) is not true then
    return jsonb_build_object('isPro', false, 'tier', 'free', 'provider', null, 'billingPeriod', null,
      'currentPeriodEnd', null, 'willRenew', false);
  end if;
  select * into a from public.progressa_current_apple_subscription(p_user_id);
  apple_runs := coalesce(a.access_until > now(), false);
  return jsonb_build_object(
    'isPro', true, 'tier', 'pro',
    'provider', case when apple_runs then 'apple' when a.access_until is not null then 'manual' else s.provider end,
    'billingPeriod', case when apple_runs then a.billing_period when a.access_until is null and s.provider = 'apple' then s.billing_period end,
    -- The next payment when it renews, otherwise the end of all access.
    'currentPeriodEnd', case when apple_runs and a.will_renew then a.access_until else s.current_period_end end,
    'willRenew', case when apple_runs then a.will_renew when a.access_until is null and s.provider = 'apple' then null else false end);
end $$;

-- Records what Apple signed; the server has verified the signature, the app and the product.
-- p_user_id: who presents a purchase, or null for a notification from Apple.
-- result: applied, unchanged (older than what is known), unknown (notification about nobody's
-- subscription), other_user, expired or revoked (a purchase that gives nothing and belongs to nobody).
create function public.progressa_apply_apple_subscription(p_user_id uuid, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  original text := p_data->>'originalTransactionId';
  purchased timestamptz := (p_data->>'purchasedAt')::timestamptz;
  expires timestamptz := (p_data->>'expiresAt')::timestamptz;
  signed timestamptz := (p_data->>'signedAt')::timestamptz;
  revoked timestamptz := (p_data->>'revokedAt')::timestamptz;
  superseded boolean := coalesce((p_data->>'superseded')::boolean, false);
  renewal_signed timestamptz := (p_data->'renewal'->>'signedAt')::timestamptz;
  owner_id uuid;
  known public.progressa_apple_subscriptions%rowtype;
  s public.subscriptions%rowtype;
  a record;
  manual_until timestamptz;
  changed boolean := false;
begin
  if original is null or purchased is null or expires is null or signed is null or p_data->>'transactionId' is null then
    raise exception 'progressa pro: incomplete Apple transaction';
  end if;
  -- Few and short calls: one at a time, so two users cannot claim one purchase.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('progressa_apple_subscriptions'));

  select user_id into owner_id from public.progressa_apple_subscriptions where original_transaction_id = original;
  if owner_id is null then -- a purchase recorded before this table existed
    select user_id into owner_id from public.subscriptions where apple_original_transaction_id = original;
  end if;
  if owner_id is null then
    if p_user_id is null then return jsonb_build_object('result', 'unknown'); end if;
    if revoked is not null then return jsonb_build_object('result', 'revoked'); end if;
    if superseded or expires <= now() then return jsonb_build_object('result', 'expired'); end if;
    owner_id := p_user_id;
  elsif owner_id <> p_user_id then
    return jsonb_build_object('result', 'other_user');
  end if;

  select * into s from public.subscriptions where user_id = owner_id for update;
  -- Keep the claim on an older purchase before the row starts to describe another one.
  insert into public.progressa_apple_subscriptions(original_transaction_id, user_id)
    select x, owner_id from unnest(array[original, s.apple_original_transaction_id]) x where x is not null
    on conflict do nothing;
  select * into known from public.progressa_apple_subscriptions where original_transaction_id = original;

  -- Within one subscription every payment has a later purchase date, also when a shorter plan follows
  -- a refunded longer one. About the same payment, the newest signature counts.
  if not superseded and (known.transaction_id is null or (purchased, signed) > (known.purchased_at, known.signed_at)) then
    -- Only Apple itself can take back a refund, not a purchase that someone presents.
    if p_user_id is not null and known.transaction_id = p_data->>'transactionId' then
      revoked := coalesce(revoked, known.revoked_at);
    end if;
    update public.progressa_apple_subscriptions set
      environment = p_data->>'environment', transaction_id = p_data->>'transactionId', product_id = p_data->>'productId',
      billing_period = p_data->>'billingPeriod', purchased_at = purchased, expires_at = expires, revoked_at = revoked,
      signed_at = signed, updated_at = now(),
      -- Renewal info from before this payment says nothing about it.
      will_renew = case when renewal_signed_at >= purchased then will_renew end,
      grace_until = case when renewal_signed_at >= purchased then grace_until end
    where original_transaction_id = original;
    changed := true;
  end if;
  if renewal_signed is not null and (known.renewal_signed_at is null or renewal_signed > known.renewal_signed_at) then
    update public.progressa_apple_subscriptions set
      will_renew = (p_data->'renewal'->>'willRenew')::boolean, grace_until = (p_data->'renewal'->>'graceUntil')::timestamptz,
      renewal_signed_at = renewal_signed, updated_at = now()
    where original_transaction_id = original;
    changed := true;
  end if;

  -- Work out the shared row again. Nothing verified yet: leave it as it is.
  select * into a from public.progressa_current_apple_subscription(owner_id);
  if a.access_until is not null then
    manual_until := greatest(s.manual_pro_until, case when s.provider is distinct from 'apple' and s.tier = 'pro'
      and s.status in ('active', 'trialing', 'past_due') then s.current_period_end end);
    insert into public.subscriptions(user_id, tier, status) values (owner_id, 'free', 'active') on conflict (user_id) do nothing;
    update public.subscriptions set apple_product_id = a.product_id, apple_original_transaction_id = a.original_transaction_id,
      updated_at = now() where user_id = owner_id;
    if a.access_until > now() then
      update public.subscriptions set tier = 'pro', provider = 'apple', billing_period = a.billing_period,
        status = case when a.expires_at > now() then 'active' else 'past_due' end,
        current_period_start = a.purchased_at, current_period_end = greatest(a.access_until, manual_until),
        manual_pro_until = case when manual_until > now() then manual_until else manual_pro_until end,
        cancel_at_period_end = a.will_renew is false, canceled_at = case when a.will_renew is false then a.renewal_signed_at end,
        ended_at = null
      where user_id = owner_id;
    elsif manual_until > now() then
      update public.subscriptions set tier = 'pro', provider = 'manual', status = 'active', current_period_end = manual_until,
        manual_pro_until = manual_until, cancel_at_period_end = false, canceled_at = null, ended_at = null
      where user_id = owner_id;
    else
      update public.subscriptions set tier = 'free', provider = 'apple', status = 'active', current_period_end = a.access_until,
        cancel_at_period_end = false, ended_at = a.access_until
      where user_id = owner_id;
    end if;
  end if;
  return jsonb_build_object('result', case when changed then 'applied' else 'unchanged' end,
    'subscription', public.progressa_subscription(owner_id));
end $$;

-- Supabase grants every new public table and function to these roles by default.
revoke all on public.progressa_apple_subscriptions from public;
revoke all on function public.progressa_current_apple_subscription(uuid), public.progressa_subscription(uuid),
  public.progressa_apply_apple_subscription(uuid, jsonb) from public;
do $$ declare r text; begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on public.progressa_apple_subscriptions from %I', r);
      execute format('revoke all on function public.progressa_current_apple_subscription(uuid), public.progressa_subscription(uuid), public.progressa_apply_apple_subscription(uuid, jsonb) from %I', r);
    end if;
  end loop;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant select on public.progressa_apple_subscriptions to service_role;
    grant execute on function public.progressa_subscription(uuid), public.progressa_apply_apple_subscription(uuid, jsonb) to service_role;
  end if;
end $$;
commit;
