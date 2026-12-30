-- Checks for 20261231_progressa_delete_user.sql. Run last, on a disposable cluster only.
create table delete_test_posts(id uuid primary key default gen_random_uuid(), author_id uuid not null references auth.users(id));
create table delete_test_comments(id uuid primary key default gen_random_uuid(), post_id uuid not null references delete_test_posts(id), author_id uuid not null references auth.users(id));
create table delete_test_loose(user_id uuid not null);
do $$
declare
  gone uuid := gen_random_uuid();
  stays uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  e uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  p uuid := gen_random_uuid();
  failed boolean := false;
begin
  insert into auth.users(id) values (gone), (stays);
  insert into auth.identities(user_id, provider, provider_id) values (gone, 'email', 'gone@example.com');
  insert into workouts(user_id) values (stays);
  insert into quantivita_accounts(id, user_id) values ('qv_gone', gone), ('qv_stays', stays);
  insert into quantivita_profiles(user_id) values (gone), (stays);
  insert into delete_test_loose values (gone), (stays);
  insert into delete_test_posts(id, author_id) values (p, gone);
  insert into delete_test_comments(post_id, author_id) values (p, gone);

  perform progressa_delete_user(gone);
  if exists (select 1 from auth.users where id = gone) or exists (select 1 from auth.identities where user_id = gone) then raise exception 'user is still there'; end if;
  if exists (select 1 from quantivita_accounts where user_id = gone) or exists (select 1 from quantivita_profiles where user_id = gone)
     or exists (select 1 from delete_test_loose where user_id = gone) or exists (select 1 from delete_test_posts where author_id = gone) then
    raise exception 'data is still there';
  end if;
  if not exists (select 1 from auth.users where id = stays) or not exists (select 1 from workouts where user_id = stays)
     or not exists (select 1 from quantivita_profiles where user_id = stays) or not exists (select 1 from delete_test_loose where user_id = stays) then
    raise exception 'someone else lost data';
  end if;
  perform progressa_delete_user(gone); -- twice is fine

  -- Somebody else's row in the way without a cascade: nothing at all is deleted.
  insert into auth.users(id) values (gone);
  insert into quantivita_profiles(user_id) values (gone);
  insert into delete_test_posts(id, author_id) values (p, gone);
  insert into delete_test_comments(post_id, author_id) values (p, stays);
  begin perform progressa_delete_user(gone); exception when foreign_key_violation then failed := true; end;
  if not failed then raise exception 'a blocked delete must fail'; end if;
  if not exists (select 1 from auth.users where id = gone) or not exists (select 1 from quantivita_profiles where user_id = gone) then
    raise exception 'a failed delete must leave everything';
  end if;

  if has_function_privilege('authenticated', 'public.progressa_delete_user(uuid)', 'execute')
     or has_function_privilege('anon', 'public.progressa_delete_user(uuid)', 'execute') then raise exception 'users may not call this'; end if;
  if not has_function_privilege('service_role', 'public.progressa_delete_user(uuid)', 'execute') then raise exception 'the server must be able to call this'; end if;
end $$;
drop table delete_test_comments, delete_test_posts, delete_test_loose;
