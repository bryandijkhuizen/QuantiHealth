begin;
-- workout_exercise_blocks.id was the one workout* table without a default, unlike workouts
-- and sets (both gen_random_uuid()) and workout_exercises/workout_health_metadata_fix_logs
-- (checked the same way). shared-db.js's addProgressaExerciseWithClient() never supplied an
-- id either, so every insert hit "null value in column "id" ... violates not-null
-- constraint" (23502) the moment Quantivita's Training-tab write parity tried to add an
-- exercise to a workout.
alter table public.workout_exercise_blocks
  alter column id set default gen_random_uuid();
commit;
