#!/bin/sh
# Prints the migration as a trial: checks before, the migration without its commit, checks after,
# and a rollback. Nothing stays. How to run it: "Social" in ../README.md.
set -eu
cd "$(dirname "$0")/.."
cat <<'SQL'
\set ON_ERROR_STOP on
begin;
create temp table before_functions on commit drop as
  select p.oid::regprocedure::text as signature, pg_get_function_result(p.oid) as result
  from pg_proc p where p.pronamespace = 'public'::regnamespace;
create temp table before_sees on commit drop as
  select u.id as viewer, p.id as post from auth.users u cross join public.posts p
  where p.author_id = u.id or p.visibility = 'public'
    or exists (select 1 from public.profile_follows f where f.follower_id = u.id and f.following_id = p.author_id and f.status = 'accepted');
create temp table before_profiles on commit drop as select user_id, profile_visibility from public.profiles;
SQL
grep -v -x -e 'begin;' -e 'commit;' migrations/20270102_progressa_social.sql
cat <<'SQL'
\echo '1. Functions that are gone or changed their answer. Expected: only run_cron_notifications().'
select b.signature from before_functions b left join pg_proc p on p.oid = to_regprocedure(b.signature)
  where p.oid is null or pg_get_function_result(p.oid) <> b.result;
\echo '2. Accounts whose privacy setting changed. Expected: 0.'
select count(*) from before_profiles b join public.profiles p using (user_id) where p.profile_visibility is distinct from b.profile_visibility;
\echo '3. Who can no longer read which posts, by kind. "newly visible" and "own posts lost" must be 0.'
with after_sees as (select u.id as viewer, p.id as post from auth.users u cross join public.posts p where social.can_view_post(u.id, p.id))
select p.visibility, a.profile_visibility as author_is, count(distinct p.id) filter (where s.post is null) as posts_now_closed_to_some,
    count(*) filter (where b.post is null) as newly_visible, count(*) filter (where s.post is null and p.author_id = b.viewer) as own_posts_lost
  from before_sees b full join after_sees s using (viewer, post) join public.posts p on p.id = post left join public.profiles a on a.user_id = p.author_id
  group by 1, 2 order by 1, 2;
\echo '4. Functions with owner rights that anon can run. Expected: none.'
select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef and has_function_privilege('anon', p.oid, 'execute')
  and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e');
\echo '5. Admins who will see the reports. Expected: at least 1.'
select count(*) from public.admins a join auth.users u on u.id = a.user_id;
\echo '6. The feeds, old and new, as the person with the most posts. Expected: rows in every column, and the same number of own posts twice.'
select author_id as busiest, count(*) as own_posts from public.posts group by 1 order by 2 desc limit 1 \gset
select set_config('test.user_id', :'busiest', true) is not null and set_config('request.jwt.claim.sub', :'busiest', true) is not null
  and set_config('request.jwt.claims', json_build_object('sub', :'busiest', 'role', 'authenticated')::text, true) is not null as signed_in;
set local role authenticated;
select :own_posts as own_posts, (select count(*) from public.posts where author_id = :'busiest') as own_readable,
  (select count(*) from public.list_feed_posts_following()) as following, (select count(*) from public.list_feed_posts_recent()) as recent,
  jsonb_array_length(public.social_feed('following')) as new_following, jsonb_array_length(public.social_feed('recent')) as new_recent,
  jsonb_array_length(public.social_people('suggestions')) as suggestions, public.social_status() as status;
reset role;
\echo '7. Row rules on files. Expected: only avatars_* and post_photos_*, none for role public.'
select policyname, roles, cmd from pg_policies where schemaname = 'storage' and tablename = 'objects' order by 1;
rollback;
\echo 'Rolled back: nothing has changed.'
SQL
