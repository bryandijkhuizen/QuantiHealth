#!/bin/sh
# Prints 20270103_progressa_social_safety.sql as a trial: checks before, the migration without its
# commit, checks after, and a rollback. Nothing stays. It prints numbers only, never what people
# wrote. How to run it: "Social" in ../README.md.
set -eu
cd "$(dirname "$0")/.."
cat <<'SQL'
\set ON_ERROR_STOP on
begin;
create temp table before_functions on commit drop as
  select p.oid::regprocedure::text as signature, pg_get_function_result(p.oid) as result from pg_proc p where p.pronamespace = 'public'::regnamespace;
create temp table before_shares on commit drop as select post_id, snapshot from public.post_workout_shares;
create temp table before_counts on commit drop as select (select count(*) from public.posts) as posts, (select count(*) from public.post_comments) as comments,
  (select count(*) from public.post_workout_shares) as shares, (select count(*) from public.profiles) as profiles, (select count(*) from storage.objects) as files, (select count(*) from public.push_devices) as old_tokens;
SQL
grep -v -x -e 'begin;' -e 'commit;' migrations/20270103_progressa_social_safety.sql
cat <<'SQL'
\echo '1. Functions that are gone or changed their answer. Expected: none.'
select b.signature from before_functions b left join pg_proc p on p.oid = to_regprocedure(b.signature) where p.oid is null or pg_get_function_result(p.oid) <> b.result;
\echo '2. Functions with owner rights that anon can run. Expected: none.'
select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef and has_function_privilege('anon', p.oid, 'execute')
  and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e');
\echo '3. Rows lost. Expected: 0 everywhere.'
select b.posts - (select count(*) from public.posts) as posts, b.comments - (select count(*) from public.post_comments) as comments, b.shares - (select count(*) from public.post_workout_shares) as shares,
  b.profiles - (select count(*) from public.profiles) as profiles, b.files - (select count(*) from storage.objects) as files, b.old_tokens - (select count(*) from public.push_devices) as old_tokens from before_counts b;
\echo '4. Stored copies of workouts. "changed" is what was cleaned for good; "still_to_clean" must be 0.'
select count(*) as copies, count(*) filter (where s.snapshot is distinct from b.snapshot) as changed, count(*) filter (where s.snapshot is distinct from social.without_health(s.snapshot)) as still_to_clean
  from before_shares b join public.post_workout_shares s using (post_id);
\echo '5. Photos without a post that the server would delete, of all post photos. Expected: 0 before the new app is out.'
select count(*) filter (where o.created_at < now() - social.unused_photo_wait() and not exists (select 1 from public.posts p where p.photo_path = o.name)) as to_delete, count(*) as all_post_photos
  from storage.objects o where o.bucket_id = 'post-photos';
\echo '6. What is there now with a word from the list. It stays; only new or changed text is refused. Many hits mean the list is too strict.'
select word, count(*) filter (where kind = 'post') as posts, count(*) filter (where kind = 'comment') as comments, count(*) filter (where kind = 'name') as names, count(*) filter (where kind = 'share') as shares
  from (select 'post' as kind, social.blocked_word(text) as word from public.posts union all select 'comment', social.blocked_word(text) from public.post_comments
    union all select 'name', coalesce(social.blocked_word(full_name), social.blocked_word(handle)) from public.profiles
    union all select 'share', coalesce(social.blocked_word(workout_title), social.blocked_word(snapshot::text)) from public.post_workout_shares) x
  where word is not null group by 1 order by 1;
\echo '7. Live data of the newest 50 workout posts, read by someone who made none of them. Expected: health is 0.'
select u.id as viewer from auth.users u where not exists (select 1 from public.posts p where p.author_id = u.id) limit 1 \gset
select set_config('test.user_id', :'viewer', true) is not null and set_config('request.jwt.claim.sub', :'viewer', true) is not null
  and set_config('request.jwt.claims', json_build_object('sub', :'viewer', 'role', 'authenticated')::text, true) is not null as signed_in;
set local role authenticated;
select count(*) as visible, count(*) filter (where coalesce(live_data->>'avg_heart_rate', live_data->>'max_heart_rate', live_data->>'calories', live_data->>'location', live_data->>'route_points', live_data->>'routePoints') is not null) as health
  from public.get_posts_workout_live_data((select array_agg(id) from (select id from public.posts where type = 'workout_share' order by created_at desc limit 50) p));
reset role;
rollback;
\echo 'Rolled back: nothing has changed.'
SQL
