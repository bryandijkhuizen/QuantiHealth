-- What was there before 20270103_progressa_social_safety.sql: posts and people for its test.
create function pg_temp.u(n int) returns uuid language sql as $$ select ('00000000-0000-4000-8000-00000000000' || n)::uuid $$;
update public.profiles set country = case when user_id = pg_temp.u(3) then 'BE' else 'NL' end;
insert into public.workouts(id, user_id, title) values (pg_temp.u(9), pg_temp.u(1), 'Run');
insert into public.workout_health_metadata values (pg_temp.u(9), 'running', 1800, 420, 151, 180, 'Park', 5000, '[[1,2]]');
insert into public.posts(author_id, type, text, rich_delta) values (pg_temp.u(1), 'workout_share', 'run', null), (pg_temp.u(1), 'workout_share', 'run 2', '[{"insert": {"calories": 420}}]');
-- The old app stored a JSON text; others a plain object.
insert into public.post_workout_shares select id, pg_temp.u(9), 'Run', case when text = 'run' then to_jsonb(s::text) else s end from public.posts,
  (select '{"groups": [], "calories": 420, "avg_heart_rate": 151, "max_heart_rate": 180, "location": "Park", "route_points": [[1,2]], "routePoints": [[1,2]], "distance_m": 5000}'::jsonb as s) x;
insert into public.profile_follows(follower_id, following_id, status) values (pg_temp.u(1), pg_temp.u(2), 'accepted'), (pg_temp.u(2), pg_temp.u(1), 'accepted'), (pg_temp.u(2), pg_temp.u(3), 'accepted'), (pg_temp.u(3), pg_temp.u(2), 'accepted');
insert into social.blocks(blocker_id, blocked_id) values (pg_temp.u(1), pg_temp.u(4));
insert into public.push_devices(user_id, fcm_token, platform) values (pg_temp.u(1), 'fcm:old', 'ios');
