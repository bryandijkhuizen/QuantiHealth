-- Checks for 20261230_progressa_plan_merge.sql. Run after tests/quantivita_identity_merge.sql,
-- then the 20261230 migration, then this file.
do $$
declare
  apple uuid; email uuid; failed boolean; lib jsonb; i int;
begin
  -- 1: plans on both sides, 2: only on the Progressa side, 3: only on the Quantivita side.
  for i in 1..3 loop
    apple := gen_random_uuid(); email := gen_random_uuid();
    insert into auth.users(id) values (apple), (email);
    insert into auth.identities(user_id, provider, provider_id, identity_data) values
      (apple, 'apple', 'sub-plans-' || i, jsonb_build_object('sub', 'sub-plans-' || i)), (email, 'email', 'plans' || i || '@example.com', '{}');
    if i <> 2 then
      insert into quantivita_plan_libraries(user_id, revision, library) values (apple, 7,
        '{"revision": 7, "plans": [{"id": "q"}], "sessions": [{"id": "qs"}], "assistantMaySchedule": true}');
    end if;
    if i <> 3 then
      insert into quantivita_plan_libraries(user_id, revision, library) values (email, 3,
        '{"revision": 3, "plans": [{"id": "p"}], "sessions": [], "templates": [{"id": "t"}], "unseenIds": ["t"], "assistantMaySchedule": false}');
    end if;

    if i = 1 then
      -- Other Quantivita data still refuses, and the refusal leaves the plans alone.
      insert into quantivita_profiles(user_id) values (email);
      failed := false;
      begin perform quantivita_merge_apple_user(apple, email); exception when raise_exception then failed := true; end;
      if not failed then raise exception 'other Quantivita data must still refuse'; end if;
      if (select library -> 'plans' from quantivita_plan_libraries where user_id = email) <> '[{"id": "p"}]' then raise exception 'refusal touched plans'; end if;
      delete from quantivita_profiles where user_id = email;
    end if;

    perform quantivita_merge_apple_user(apple, email);
    if exists (select 1 from auth.users where id = apple) then raise exception 'source user stays (%)', i; end if;
    select library into lib from quantivita_plan_libraries where user_id = email;
    if i = 1 and (lib -> 'plans' <> '[{"id": "q"}, {"id": "p"}]' or lib -> 'sessions' <> '[{"id": "qs"}]' or lib -> 'templates' <> '[{"id": "t"}]'
        or lib -> 'unseenIds' <> '["t"]' or lib ->> 'revision' <> '8' or (lib ->> 'assistantMaySchedule')::boolean) then
      raise exception 'joined library: %', lib;
    end if;
    if i = 2 and lib -> 'plans' <> '[{"id": "p"}]' then raise exception 'progressa plans lost: %', lib; end if;
    if i = 3 and lib -> 'plans' <> '[{"id": "q"}]' then raise exception 'quantivita plans lost: %', lib; end if;
  end loop;
  if has_function_privilege('authenticated', 'quantivita_merge_apple_user(uuid, uuid)', 'execute')
     or has_function_privilege('anon', 'quantivita_merge_apple_user(uuid, uuid)', 'execute') then
    raise exception 'merge must stay service_role only';
  end if;
end $$;
