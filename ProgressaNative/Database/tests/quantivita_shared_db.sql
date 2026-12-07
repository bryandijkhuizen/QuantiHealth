-- Run in a disposable database with the migration and a minimal auth.users stub installed:
--   create table if not exists auth.users(id uuid primary key);
do $$
declare
  pu uuid := gen_random_uuid(); w uuid := gen_random_uuid();
begin
  insert into auth.users values(pu);
  insert into quantivita_accounts(id, progressa_user_id) values('qv_test', pu);
  insert into workouts(id, user_id, apple_health_workout_id, strava_activity_id, quantivita_account_id, quantivita_workout_id, notes)
    values(w, pu, gen_random_uuid(), '123456789', 'qv_test', 'local-abc123', 'synced from health import');
  insert into health_daily_entries(quantivita_account_id, date, steps) values('qv_test', '2026-12-07', 8000);
  insert into quantivita_integrations(quantivita_account_id, provider, metadata) values('qv_test', 'strava', '{}'::jsonb);

  if not exists(select 1 from workouts where id = w and quantivita_account_id = 'qv_test') then
    raise exception 'workout link';
  end if;

  begin
    insert into workouts(id, user_id, strava_activity_id) values(gen_random_uuid(), pu, '123456789');
    raise exception 'duplicate strava id should have been rejected';
  exception when unique_violation then
    null;
  end;

  begin
    insert into workouts(id, user_id, quantivita_account_id, quantivita_workout_id) values(gen_random_uuid(), pu, 'qv_test', 'local-abc123');
    raise exception 'duplicate (account, quantivita_workout_id) should have been rejected';
  exception when unique_violation then
    null;
  end;

  delete from quantivita_accounts where id = 'qv_test';
  if exists(select 1 from health_daily_entries where quantivita_account_id = 'qv_test') then
    raise exception 'cascade delete';
  end if;
end $$;
