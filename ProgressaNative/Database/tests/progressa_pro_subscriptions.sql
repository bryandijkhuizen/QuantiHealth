-- Checks for 20270101_progressa_pro_subscriptions.sql. Run after its fixture and the migration, on a
-- disposable cluster only.
create schema pro_test;
-- An Apple payment: n numbers the payments of one subscription, a month apart; signed says how many
-- minutes ago Apple signed it.
create function pro_test.tx(original text, n integer, starts timestamptz, ends timestamptz, signed numeric, extra jsonb default '{}')
returns jsonb language sql as $$
  select jsonb_build_object('originalTransactionId', original, 'transactionId', original || '-' || n, 'productId', 'progressa_pro_monthly_billing',
    'billingPeriod', 'monthly', 'environment', 'Production', 'purchasedAt', starts, 'expiresAt', ends,
    'signedAt', now() - make_interval(secs => (signed * 60)::double precision)) || extra $$;
create function pro_test.renewal(will boolean, signed numeric, grace timestamptz default null) returns jsonb language sql as $$
  select jsonb_build_object('renewal', jsonb_build_object('willRenew', will, 'graceUntil', grace,
    'signedAt', now() - make_interval(secs => (signed * 60)::double precision))) $$;
create function pro_test.is(what text, got anyelement, wanted anyelement) returns void language plpgsql as $$
begin if got is distinct from wanted then raise exception '%: got %, wanted %', what, got, wanted; end if; end $$;
create function pro_test.person() returns uuid language plpgsql as $$
declare u uuid := gen_random_uuid(); begin insert into auth.users(id) values (u); return u; end $$;

do $$
declare
  u uuid; other uuid; r jsonb; row subscriptions%rowtype; until timestamptz; t jsonb;
  d interval := interval '1 day'; n timestamptz := now();
begin
  -- A first purchase; the same one again changes nothing.
  u := pro_test.person(); other := pro_test.person();
  perform pro_test.is('new user', progressa_subscription(u), '{"isPro":false,"tier":"free","provider":null,"billingPeriod":null,"currentPeriodEnd":null,"willRenew":false}'::jsonb);
  perform pro_test.is('no row at all', progressa_subscription(gen_random_uuid())->>'isPro', 'false');
  t := pro_test.tx('A', 1, n - 2 * d, n + 28 * d, 60);
  perform pro_test.is('unknown notification', progressa_apply_apple_subscription(null, t), '{"result":"unknown"}'::jsonb);
  perform pro_test.is('unknown leaves nothing', (select count(*) from progressa_apple_subscriptions), 0::bigint);
  r := progressa_apply_apple_subscription(u, t);
  perform pro_test.is('purchase', r->>'result', 'applied');
  perform pro_test.is('purchase view', r->'subscription', jsonb_build_object('isPro', true, 'tier', 'pro', 'provider', 'apple', 'billingPeriod', 'monthly', 'currentPeriodEnd', n + 28 * d, 'willRenew', null));
  perform pro_test.is('effective tier', effective_tier(u), 'pro');
  perform pro_test.is('profile tier', (select tier from profiles where user_id = u), 'pro');
  perform pro_test.is('twice', progressa_apply_apple_subscription(u, t)->>'result', 'unchanged');
  perform pro_test.is('someone else', progressa_apply_apple_subscription(other, t), '{"result":"other_user"}'::jsonb);
  perform pro_test.is('someone else has nothing', effective_tier(other), 'free');

  -- Auto-renew off and on, delivered in the wrong order.
  perform progressa_apply_apple_subscription(null, t || pro_test.renewal(false, 40));
  select * into row from subscriptions where user_id = u;
  perform pro_test.is('canceled', row.cancel_at_period_end and row.canceled_at is not null, true);
  perform pro_test.is('canceled still pro', progressa_subscription(u)->>'isPro', 'true');
  perform pro_test.is('late message', progressa_apply_apple_subscription(null, t || pro_test.renewal(true, 50))->>'result', 'unchanged');
  perform pro_test.is('still off', progressa_subscription(u)->>'willRenew', 'false');
  perform progressa_apply_apple_subscription(null, t || pro_test.renewal(true, 30));
  perform pro_test.is('on again', progressa_subscription(u)->>'willRenew', 'true');

  -- Renewal; an older payment does not bring the period back, and refunding it leaves this one alone.
  perform progressa_apply_apple_subscription(null, pro_test.tx('A', 2, n - d, n + 58 * d, 20) || pro_test.renewal(true, 20));
  perform pro_test.is('renewed', (progressa_subscription(u)->>'currentPeriodEnd')::timestamptz, n + 58 * d);
  perform pro_test.is('replay', progressa_apply_apple_subscription(u, t)->>'result', 'unchanged');
  perform progressa_apply_apple_subscription(null, pro_test.tx('A', 1, n - 2 * d, n + 28 * d, 10, jsonb_build_object('revokedAt', n)));
  perform pro_test.is('still renewed', (progressa_subscription(u)->>'currentPeriodEnd')::timestamptz, n + 58 * d);

  -- A refund ends it. Presenting the purchase again never undoes that, a reversal by Apple does.
  perform progressa_apply_apple_subscription(null, pro_test.tx('A', 2, n - d, n + 58 * d, 8, jsonb_build_object('revokedAt', n)));
  perform pro_test.is('refunded', effective_tier(u), 'free');
  perform pro_test.is('refunded profile', (select tier from profiles where user_id = u), 'free');
  perform progressa_apply_apple_subscription(u, pro_test.tx('A', 2, n - d, n + 58 * d, 20));
  perform progressa_apply_apple_subscription(u, pro_test.tx('A', 2, n - d, n + 58 * d, 7));
  perform pro_test.is('refund stays', effective_tier(u), 'free');
  perform progressa_apply_apple_subscription(null, pro_test.tx('A', 2, n - d, n + 58 * d, 6));
  perform pro_test.is('refund reversed', effective_tier(u), 'pro');
  -- A new, shorter purchase after a refund counts, although it ends earlier.
  perform progressa_apply_apple_subscription(null, pro_test.tx('A', 2, n - d, n + 58 * d, 5, jsonb_build_object('revokedAt', n)));
  perform progressa_apply_apple_subscription(u, pro_test.tx('A', 3, n, n + 30 * d, 4));
  perform pro_test.is('bought again', (progressa_subscription(u)->>'currentPeriodEnd')::timestamptz, n + 30 * d);
  -- Replaced by an upgrade: the old payment says nothing, the new one does.
  perform pro_test.is('superseded', progressa_apply_apple_subscription(null, pro_test.tx('A', 3, n, n + 30 * d, 3, '{"superseded":true}'))->>'result', 'unchanged');
  perform progressa_apply_apple_subscription(null, pro_test.tx('A', 4, n + interval '1 second', n + 365 * d, 2, '{"productId":"progressa_pro_annual_billing","billingPeriod":"yearly"}'));
  perform pro_test.is('yearly', progressa_subscription(u)->>'billingPeriod', 'yearly');
  perform pro_test.is('one row', (select count(*) from subscriptions where user_id = u), 1::bigint);

  -- Purchases that give nothing are not recorded.
  u := pro_test.person();
  perform pro_test.is('expired', progressa_apply_apple_subscription(u, pro_test.tx('B', 1, n - 31 * d, n - d, 1)), '{"result":"expired"}'::jsonb);
  perform pro_test.is('revoked', progressa_apply_apple_subscription(u, pro_test.tx('B', 1, n - d, n + 9 * d, 1, jsonb_build_object('revokedAt', n))), '{"result":"revoked"}'::jsonb);
  perform pro_test.is('superseded, new', progressa_apply_apple_subscription(u, pro_test.tx('B', 1, n - d, n + 9 * d, 1, '{"superseded":true}')), '{"result":"expired"}'::jsonb);
  perform pro_test.is('nothing recorded', (select count(*) from progressa_apple_subscriptions where user_id = u), 0::bigint);

  -- Grace period, then the end of it, then a recovered payment.
  u := pro_test.person();
  insert into progressa_apple_subscriptions(original_transaction_id, user_id) values ('C', u);
  t := pro_test.tx('C', 1, n - 31 * d, n - d, 30);
  perform progressa_apply_apple_subscription(null, t || pro_test.renewal(true, 30, n + 5 * d));
  select * into row from subscriptions where user_id = u;
  perform pro_test.is('grace', row.status || effective_tier(u), 'past_duepro');
  perform pro_test.is('grace end', (progressa_subscription(u)->>'currentPeriodEnd')::timestamptz, n + 5 * d);
  perform progressa_apply_apple_subscription(null, t || pro_test.renewal(true, 20));
  perform pro_test.is('grace over', effective_tier(u), 'free');
  perform pro_test.is('known and expired is no error', progressa_apply_apple_subscription(u, t) ? 'subscription', true);
  perform progressa_apply_apple_subscription(null, pro_test.tx('C', 2, n, n + 30 * d, 10) || pro_test.renewal(true, 10));
  perform pro_test.is('recovered', effective_tier(u), 'pro');

  -- A manual grant that lasts longer than Apple: kept while Apple runs, after a refund and after expiry.
  u := pro_test.person(); until := n + 400 * d;
  update subscriptions set tier = 'pro', provider = 'manual', current_period_end = until where user_id = u; -- manual_pro_until not filled
  perform progressa_apply_apple_subscription(u, pro_test.tx('D', 1, n, n + 30 * d, 30) || pro_test.renewal(true, 30));
  select * into row from subscriptions where user_id = u;
  perform pro_test.is('row keeps the grant', array[row.current_period_end, row.manual_pro_until], array[until, until]);
  perform pro_test.is('apple is shown', progressa_subscription(u)->>'provider', 'apple');
  perform pro_test.is('next payment is shown', (progressa_subscription(u)->>'currentPeriodEnd')::timestamptz, n + 30 * d);
  perform progressa_apply_apple_subscription(null, pro_test.tx('D', 1, n, n + 30 * d, 20) || pro_test.renewal(false, 20));
  perform pro_test.is('without renewal the end of access is shown', (progressa_subscription(u)->>'currentPeriodEnd')::timestamptz, until);
  perform progressa_apply_apple_subscription(null, pro_test.tx('D', 1, n, n + 30 * d, 10, jsonb_build_object('revokedAt', n)));
  perform pro_test.is('manual goes on', progressa_subscription(u) - 'currentPeriodEnd', '{"isPro":true,"tier":"pro","provider":"manual","billingPeriod":null,"willRenew":false}'::jsonb);
  perform pro_test.is('manual end', (select current_period_end from subscriptions where user_id = u), until);
  perform progressa_apply_apple_subscription(null, pro_test.tx('D', 2, n, n + 1 * d, 5));
  perform pro_test.is('again beside it', (select current_period_end from subscriptions where user_id = u), until);
  -- A grant given while Apple runs, and a short grant beside a longer Apple period.
  u := pro_test.person();
  perform progressa_apply_apple_subscription(u, pro_test.tx('E', 1, n, n + 90 * d, 30));
  perform grant_manual_pro_months(u, 1);
  perform progressa_apply_apple_subscription(u, pro_test.tx('E', 1, n, n + 90 * d, 30));
  perform pro_test.is('the longer one', (select current_period_end from subscriptions where user_id = u), n + 90 * d);
  perform progressa_apply_apple_subscription(null, pro_test.tx('E', 1, n, n + 90 * d, 20, jsonb_build_object('revokedAt', n)));
  perform pro_test.is('back to the grant', (select current_period_end from subscriptions where user_id = u), n + interval '1 month');

  -- Two Apple subscriptions of one user: a test purchase does not hide a real one, both stay theirs.
  u := pro_test.person();
  perform progressa_apply_apple_subscription(u, pro_test.tx('F', 1, n, n + 10 * d, 30));
  perform progressa_apply_apple_subscription(u, pro_test.tx('G', 1, n, n + 90 * d, 30, '{"environment":"Sandbox"}'));
  perform pro_test.is('real one', (select apple_original_transaction_id from subscriptions where user_id = u), 'F');
  perform progressa_apply_apple_subscription(null, pro_test.tx('F', 1, n, n + 10 * d, 20, jsonb_build_object('revokedAt', n)));
  perform pro_test.is('the other', (select apple_original_transaction_id from subscriptions where user_id = u), 'G');
  perform pro_test.is('F is still theirs', progressa_apply_apple_subscription(other, pro_test.tx('F', 1, n, n + 10 * d, 5)), '{"result":"other_user"}'::jsonb);

  -- Recorded before this migration: only that user, also after another purchase took over the row.
  u := pro_test.person();
  update subscriptions set tier = 'pro', provider = 'apple', current_period_end = n + 3 * d, apple_original_transaction_id = 'H' where user_id = u;
  perform pro_test.is('legacy view', progressa_subscription(u)->>'provider', 'apple');
  perform pro_test.is('legacy owner', progressa_apply_apple_subscription(other, pro_test.tx('H', 1, n, n + 30 * d, 30)), '{"result":"other_user"}'::jsonb);
  perform progressa_apply_apple_subscription(u, pro_test.tx('I', 1, n, n + 30 * d, 30));
  perform pro_test.is('legacy claim', progressa_apply_apple_subscription(other, pro_test.tx('H', 1, n, n + 30 * d, 30)), '{"result":"other_user"}'::jsonb);
  perform pro_test.is('legacy notification', progressa_apply_apple_subscription(null, pro_test.tx('H', 1, n, n + 60 * d, 30))->>'result', 'applied');

  -- Deleting the user takes the Apple rows along.
  perform progressa_delete_user(u);
  perform pro_test.is('deleted', (select count(*) from progressa_apple_subscriptions where user_id = u), 0::bigint);
end $$;

-- Rights.
do $$
declare f text; r text; u uuid := pro_test.person(); denied boolean := false;
begin
  foreach r in array array['anon', 'authenticated'] loop
    for f in select p.oid::regprocedure::text from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in (
      'activate_pro', 'admin_activate_pro', 'extend_subscription_months', 'grant_manual_pro_months', 'force_reward_referral_and_grant_pro',
      'schedule_downgrade', 'process_subscription_expirations', 'progressa_subscription', 'progressa_apply_apple_subscription', 'progressa_current_apple_subscription')
    loop
      if has_function_privilege(r, f, 'execute') then raise exception '% can run %', r, f; end if;
      if f not like '%current_apple%' and not has_function_privilege('service_role', f, 'execute') then raise exception 'the server cannot run %', f; end if;
    end loop;
    if has_table_privilege(r, 'progressa_apple_subscriptions', 'select') then raise exception '% can read Apple data', r; end if;
  end loop;
  if (select count(*) from pg_policies where tablename = 'subscriptions' and cmd <> 'SELECT') <> 0 then raise exception 'a write policy is left'; end if;

  perform set_config('test.user_id', u::text, true);
  set local role authenticated;
  if (select count(*) from subscriptions) <> 1 then raise exception 'users must see their own subscription, and only that'; end if;
  begin update subscriptions set tier = 'pro'; exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'a user must not change a subscription'; end if;
  denied := false;
  begin perform activate_pro(u); exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'a user must not activate pro'; end if;
  reset role;
end $$;
-- The view follows the row rules and is read only.
do $$
declare u uuid := pro_test.person(); other uuid := pro_test.person(); seen bigint;
begin
  perform set_config('test.user_id', u::text, true);
  set local role authenticated;
  select count(*) into seen from v_subscription_effective;
  reset role;
  perform pro_test.is('own row through the view', seen, 1::bigint);
  perform pro_test.is('anon reads the view', has_table_privilege('anon', 'v_subscription_effective', 'select'), false);
  perform pro_test.is('user writes the view', has_table_privilege('authenticated', 'v_subscription_effective', 'insert, update, delete, truncate'), false);
end $$;

drop schema pro_test cascade;
