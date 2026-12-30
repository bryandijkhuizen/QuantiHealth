-- Run after 20270104_progressa_old_push_tokens.sql, on a disposable cluster.
begin;
do $$ begin
  if exists (select 1 from public.push_devices) or exists (select 1 from public.push_tokens) then raise exception 'FAILED: tokens left'; end if;
end $$;
-- What app 1.6.2 may do: no error, nothing kept.
select set_config('test.user_id', '00000000-0000-4000-8000-000000000001', true);
set local role authenticated;
insert into public.push_devices(user_id, fcm_token, platform) values (auth.uid(), 'fcm:new', 'ios') on conflict (user_id, platform) do update set fcm_token = excluded.fcm_token;
insert into public.push_tokens(user_id, token) values (auth.uid(), 'fcm:new');
delete from public.push_devices where user_id = auth.uid();
reset role;
do $$ begin
  if exists (select 1 from public.push_devices) or exists (select 1 from public.push_tokens) then raise exception 'FAILED: a token was kept'; end if;
end $$;
select 'progressa old push tokens: all checks passed' as result;
rollback;
