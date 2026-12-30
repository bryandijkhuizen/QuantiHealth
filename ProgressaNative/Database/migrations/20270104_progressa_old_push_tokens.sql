-- Deletes the Firebase tokens of the old app for good. Nothing sends to them since
-- 20270102_progressa_social.sql; Apple's tokens are in social.push_tokens.
-- Apply only after a separate yes: this cannot be undone.
--
-- The tables stay, empty: app 1.6.2 may still write its token when it opens, and gets no error. What
-- it writes is not kept.
begin;
set local lock_timeout = '5s';
set local role postgres;

create function social.keep_nothing() returns trigger language plpgsql set search_path = '' as $$ begin return null; end $$;
revoke all on function social.keep_nothing() from public, anon, authenticated;
create trigger social_keep_nothing before insert on public.push_devices for each row execute function social.keep_nothing();
create trigger social_keep_nothing before insert on public.push_tokens for each row execute function social.keep_nothing();
delete from public.push_devices;
delete from public.push_tokens;
commit;
