-- Run in a disposable database with:
--   create table if not exists auth.users(id uuid primary key);
-- then base_schema_fixture.sql (creates workout_exercise_blocks exactly as it stood before
-- this migration: id with no default), then this migration
-- (20261209_workout_exercise_blocks_id_default.sql), then this file. Verified by running it
-- this way against a throwaway database on the homeserver's own Postgres (dropped after).
do $$
declare
  u uuid := gen_random_uuid(); e uuid := gen_random_uuid(); w uuid := gen_random_uuid();
  generated uuid; supplied uuid := gen_random_uuid();
begin
  insert into auth.users values(u);
  insert into exercises(id, user_id) values(e, u);
  insert into workouts(id, user_id) values(w, u);

  -- The bug this migration fixes: before it, this insert (no id given, exactly what
  -- addProgressaExerciseWithClient in shared-db.js sends) failed with 23502 "null value in
  -- column "id" ... violates not-null constraint".
  insert into workout_exercise_blocks(workout_id, exercise_id, sort_order) values(w, e, 0)
    returning id into generated;
  if generated is null then raise exception 'id default did not fill in a value'; end if;

  -- The companion client-side fix (shared-db.js now accepts an id and upserts on it): a
  -- client-supplied id must still work, landing on exactly that row.
  insert into workout_exercise_blocks(id, workout_id, exercise_id, sort_order) values(supplied, w, e, 1);
  if not exists(select 1 from workout_exercise_blocks where id = supplied) then
    raise exception 'client-supplied id was not honored';
  end if;

  raise notice 'workout_exercise_blocks id default: OK (generated=%, supplied=%)', generated, supplied;
end $$;
