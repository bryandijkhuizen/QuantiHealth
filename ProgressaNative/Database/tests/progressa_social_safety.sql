-- Run after progressa_social_fixture.sql, 20270102_progressa_social.sql, progressa_social_safety_before.sql
-- and 20270103_progressa_social_safety.sql, on a disposable cluster.
-- 1 Ann is the author. 2 Ben is a friend, 3 Cas is private and a stranger, 4 Dee is blocked by Ann, 5 is an admin.
begin;
create function pg_temp.u(n int) returns uuid language sql as $$ select ('00000000-0000-4000-8000-00000000000' || n)::uuid $$;
create function pg_temp.be(n int) returns void language plpgsql as $$ begin
  execute 'reset role'; perform set_config('test.user_id', coalesce(pg_temp.u(n)::text, ''), true);
  execute case when n is null then 'set local role anon' else 'set local role authenticated' end; end $$;
create function pg_temp.ok(good boolean, what text) returns void language plpgsql as $$ begin
  if good is not true then raise exception 'FAILED: %', what; end if; end $$;
-- Runs it and gives the message it fails with; a success fails the test.
create function pg_temp.refused(sql text, what text) returns text language plpgsql as $$ begin
  begin execute sql; exception when others then return sqlerrm; end; raise exception 'FAILED, was allowed: %', what; end $$;
create function pg_temp.told(n int, kind text) returns setof jsonb language sql security definer as $$
  select payload || jsonb_build_object('nid', id, 'actor', actor_id, 'post', post_id) from public.notifications where user_id = pg_temp.u(n) and type = kind order by created_at $$;
create function pg_temp.post(name text) returns uuid language sql security definer as $$ select id from public.posts where text = name $$;
grant execute on all functions in schema pg_temp to public;

-- ===== 1. Health data. The posts are from before the migration.
create function pg_temp.live(name text) returns jsonb language sql as $$ select live_data from public.get_posts_workout_live_data(array[pg_temp.post(name)]) $$;
grant execute on function pg_temp.live(text) to public;
select pg_temp.be(1);
select pg_temp.ok(pg_temp.live('run') @> '{"avg_heart_rate": 151, "max_heart_rate": 180, "calories": 420, "location": "Park", "route_points": [[1,2]], "routePoints": [[1,2]], "distance_m": 5000}', 'the author still gets everything');
create temp table fields as select array_agg(k order by k) as names from jsonb_object_keys(pg_temp.live('run')) k; grant select on fields to public;
select pg_temp.be(n) is null and pg_temp.ok(
    (select array_agg(k order by k) from jsonb_object_keys(pg_temp.live('run')) k) = (select names from fields)
    and pg_temp.live('run') @> '{"avg_heart_rate": null, "max_heart_rate": null, "calories": null, "location": null, "route_points": null, "routePoints": null, "distance_m": 5000, "activity_type": "running"}',
  'same fields, no health data, for ' || n) is null from unnest(array[2, 3, 5]) n;
select pg_temp.be(4); select pg_temp.ok(pg_temp.live('run') is null, 'blocked: no row');
select pg_temp.be(null); select pg_temp.refused('select * from public.get_posts_workout_live_data(''{}'')', 'not signed in');
-- Every other way to read the stored copy, in both ways it was stored.
create function pg_temp.has_health(t text) returns boolean language sql as $$ select coalesce(t ~* '(heart_?rate|calories|location|route_?points)[\\"]*: *[\\]*["0-9\[]', false) $$;
grant execute on function pg_temp.has_health(text) to public;
select pg_temp.ok(pg_temp.has_health('{"calories": 420}') and pg_temp.has_health(to_jsonb('{"location": "Park"}'::text)::text) and not pg_temp.has_health('{"calories": null, "groups": []}'), 'the test itself can see it');
create function pg_temp.leaks() returns void language plpgsql as $$ declare t text; n int; begin
  foreach t in array array['select snapshot::text from public.post_workout_shares', 'select rich_delta::text from public.posts', 'select snapshot from public.list_feed_posts()', 'select workout_snapshot::text from public.list_feed_posts_following()',
    'select workout_snapshot from public.list_feed_posts_popular()', 'select workout_snapshot from public.list_feed_posts_recent()', 'select snapshot::text from public.list_following_feed_posts()', 'select snapshot::text from public.feed_posts()',
    'select snapshot::text from public.list_posts_for_profile(pg_temp.u(1))', 'select snapshot from public.list_posts_for_public_profile(pg_temp.u(1), 30)', 'select public.social_feed(''recent'')::text', 'select public.social_feed(''popular'')::text',
    'select public.social_feed(''following'')::text', 'select public.social_profile_posts(pg_temp.u(1))::text', 'select public.social_post(pg_temp.post(''run''))::text']
  loop execute 'select count(*) from (' || t || ') q(x) where pg_temp.has_health(x)' into n;
    if n > 0 then raise exception 'FAILED: % finds health data with %', auth.uid(), t; end if; end loop; end $$;
grant execute on function pg_temp.leaks() to public;
select pg_temp.be(n) is null and pg_temp.leaks() is null from unnest(array[2, 3, 5]) n;
select pg_temp.be(3);
select pg_temp.ok((select jsonb_typeof(snapshot) = 'string' and (snapshot #>> '{}')::jsonb @> '{"distance_m": 5000, "groups": [], "avg_heart_rate": null}' from public.post_workout_shares where post_id = pg_temp.post('run')), 'the rest of an old run is still there, stored the same way');
-- A new one, through the function of the old app and directly.
select pg_temp.be(1);
select public.create_workout_share_post(pg_temp.u(9), 'New run', '{"avgHeartRate": 151, "groups": [{"exercise_name": "Bench", "sets": [{"reps": 5, "maxHeartRate": 180}]}]}', 'new run') is not null;
update public.post_workout_shares set snapshot = snapshot || '{"calories": 420, "routePoints": [[1, 2]]}' where post_id = pg_temp.post('new run');
select pg_temp.be(3); select pg_temp.leaks();
select pg_temp.ok((select snapshot @> '{"groups": [{"exercise_name": "Bench", "sets": [{"reps": 5}]}]}' from public.post_workout_shares where post_id = pg_temp.post('new run')), 'sets stay');

-- ===== 2. Photos
select pg_temp.be(1);
insert into storage.objects(bucket_id, name) select 'post-photos', pg_temp.u(1) || '/' || f from unnest(array['used', 'unused', 'fresh', 'late']) f;
insert into public.posts(author_id, type, text, photo_path) values (pg_temp.u(1), 'post', 'photo', pg_temp.u(1) || '/used');
select pg_temp.refused('select public.progressa_claim_unused_photos()', 'a user claims photos'); select pg_temp.refused('select public.progressa_purge_reports()', 'a user purges');
reset role;
insert into storage.objects(bucket_id, name, created_at) values ('avatars', pg_temp.u(1) || '/unused', now() - interval '1 year');
update storage.objects set created_at = now() - interval '2 hours' where bucket_id = 'post-photos' and name not like '%/fresh';
create function pg_temp.claim() returns text[] language plpgsql as $$ declare r text[]; begin
  set local role service_role; select coalesce(array_agg(split_part(p, '/', 2) order by p), '{}') into r from public.progressa_claim_unused_photos() p; reset role; return r; end $$;
select pg_temp.ok(pg_temp.claim() = array['late', 'unused'], 'only old photos without a post, only in post-photos');
select pg_temp.ok(pg_temp.claim() = '{}', 'claimed once');
select pg_temp.be(1);
select pg_temp.ok(pg_temp.refused('insert into public.posts(author_id, type, photo_path) values (pg_temp.u(1), ''post'', pg_temp.u(1) || ''/late'')', 'a post with a photo that is being deleted') like 'This photo is no longer there%', 'says so');
select pg_temp.refused('update public.posts set photo_path = pg_temp.u(1) || ''/late'' where text = ''photo''', 'an edit to such a photo');
reset role; delete from storage.objects where name like '%/unused' and bucket_id = 'post-photos'; update social.unused_photos set claimed_at = now() - interval '11 minutes';
select pg_temp.ok(pg_temp.claim() = array['late'], 'one that is still there comes back');
-- The old app deletes a post without its photo; so does deleting an account.
select pg_temp.be(1); delete from public.posts where text = 'photo';
reset role; select pg_temp.ok(pg_temp.claim() = array['used'], 'the photo of a deleted post');
update social.unused_photos set claimed_at = now() - interval '8 days'; delete from storage.objects where bucket_id = 'post-photos' and name like '%/late';
select pg_temp.claim(); select pg_temp.ok(not exists (select 1 from social.unused_photos where path like '%/late'), 'the note about it goes too');

-- ===== 3. Country. Ann is public, Cas is private; Ben follows Cas, Ann does not.
create function pg_temp.countries(whose int) returns text[] language sql as $$
  select array_agg(distinct coalesce(c, '-')) from (
    select country from public.profiles_by_ids(array[pg_temp.u(whose)::text]) union all select country from public.search_users((select full_name from public.public_profiles where user_id = pg_temp.u(whose))) where user_id = pg_temp.u(whose)
    union all select country from public.suggest_users(99) where user_id = pg_temp.u(whose)
    union all select country from public.list_followers(pg_temp.u(2)) where user_id = pg_temp.u(whose) union all select country from public.list_following(pg_temp.u(2)) where user_id = pg_temp.u(whose)) q(c) $$;
grant execute on function pg_temp.countries(int) to public;
select pg_temp.be(1); select pg_temp.ok(pg_temp.countries(3) = '{-}' and pg_temp.countries(1) = '{NL}', 'private: not for a stranger; your own yes');
select pg_temp.be(5); select pg_temp.ok(pg_temp.countries(3) = '{-}' and pg_temp.countries(1) = '{NL}', 'nor for an admin; public: yes');
select pg_temp.be(2); select pg_temp.ok(pg_temp.countries(3) = '{BE}', 'private: for a follower');
select pg_temp.be(3); select pg_temp.ok(pg_temp.countries(3) = '{BE}', 'private: for yourself');
select pg_temp.be(4); select pg_temp.ok(pg_temp.countries(1) is null, 'blocked: nothing');
select pg_temp.be(null); select pg_temp.refused('select * from public.search_users(''Ann'')', 'not signed in');

-- ===== 4. Decisions
select pg_temp.be(2); select public.social_report('post', pg_temp.post('run'), 'harassment', 'secret words of ben');
select pg_temp.be(3); select public.social_report('post', pg_temp.post('run'), 'harassment'); select public.social_report('user', pg_temp.u(1), 'spam');
select pg_temp.be(5); select public.social_moderate('post', pg_temp.post('run'), 'hide'); select public.social_moderate('post', pg_temp.post('run'), 'hide');
select pg_temp.ok((select count(*) = 1 and bool_and(t->>'message' = 'Your post was hidden. Reason: bullying or harassment. You can ask us to look again.' and (t->>'can_appeal')::boolean and t->>'post' is not null) from pg_temp.told(1, 'moderation_hidden') t), 'the author hears it once, with the reason');
select pg_temp.ok((select count(*) = 1 and bool_and(t->>'message' = 'Thank you for your report. We looked at the post and hid it.' and t->>'post' is null) from pg_temp.told(n, 'report_handled') t), 'who reported hears it once: ' || n) from unnest(array[2, 3]) n;
select pg_temp.be(1);
select pg_temp.ok(not (public.social_notifications()::text || (select jsonb_agg(to_jsonb(n)) from public.list_notifications_inbox() n)::text) ~ 'secret|report_handled'
  and (select bool_and(t->>'actor' is null) and not bool_or(t::text like '%' || pg_temp.u(2) || '%' or t::text like '%' || pg_temp.u(3) || '%') from pg_temp.told(1, 'moderation_hidden') t), 'nothing about who reported');
select pg_temp.ok((public.social_post(pg_temp.post('run'))->>'hidden')::boolean, 'the author can still open it');
select public.create_notification(pg_temp.u(1), null, k, '{"can_appeal": true}') from unnest(array['moderation_hidden', 'moderation_restored', 'report_handled']) k;
select pg_temp.ok((select count(*) = 1 from pg_temp.told(1, 'moderation_hidden')), 'nobody makes such a notification for themselves');
-- Asking to look again: the author only, once.
create temp table notice as select (t->>'nid')::uuid as id from pg_temp.told(1, 'moderation_hidden') t; grant select on notice to public;
select pg_temp.refused('select public.social_appeal((select id from notice), ''  '')', 'an empty appeal');
select pg_temp.be(2); select pg_temp.refused('select public.social_appeal((select id from notice), ''x'')', 'someone else appeals');
select pg_temp.be(null); select pg_temp.refused('select public.social_appeal((select id from notice), ''x'')', 'not signed in');
select pg_temp.be(1); select public.social_appeal((select id from notice), 'it was a joke');
select pg_temp.refused('select public.social_appeal((select id from notice), ''again'')', 'a second appeal');
select pg_temp.be(5);
select pg_temp.ok((select e->'details' = '["The author: it was a joke", "secret words of ben"]' and (e->>'reports')::int >= 1 from jsonb_array_elements(public.social_reports()) e where e->>'target_type' = 'post')
  or (select e->'details' = '["The author: it was a joke"]' from jsonb_array_elements(public.social_reports()) e where e->>'target_type' = 'post'), 'the admin reads it');
select public.social_moderate('post', pg_temp.post('run'), 'hide');
select pg_temp.ok((select array_agg(t->>'can_appeal' order by t->>'can_appeal') = '{false,true}' from pg_temp.told(1, 'moderation_hidden') t), 'the answer: it stays hidden, and that is final');
select public.social_moderate('post', pg_temp.post('run'), 'dismiss');
select pg_temp.ok((select count(*) = 0 from pg_temp.told(1, 'moderation_hidden')) and (select count(*) = 1 from pg_temp.told(1, 'moderation_restored')) and (select count(*) = 1 from pg_temp.told(2, 'report_handled')), 'visible again; who reported hears nothing new');
-- An account, and a report that changes nothing.
select public.social_moderate('user', pg_temp.u(1), 'dismiss');
select pg_temp.ok((select count(*) = 1 from pg_temp.told(1, 'moderation_restored')) and exists (select 1 from pg_temp.told(3, 'report_handled') t where t->>'message' like '%account and decided that it can stay.'), 'dismissed: only who reported hears it');
select pg_temp.be(3); select public.social_report('user', pg_temp.u(1), 'spam'); select pg_temp.be(5); select public.social_moderate('user', pg_temp.u(1), 'hide');
select pg_temp.be(1); select pg_temp.ok(exists (select 1 from jsonb_array_elements(public.social_notifications()) n where n->'payload'->>'message' like 'Your account was hidden. Reason: spam%'), 'a hidden account can read why');
select public.social_appeal((select (t->>'nid')::uuid from pg_temp.told(1, 'moderation_hidden') t), 'please'); select pg_temp.be(5); select public.social_moderate('user', pg_temp.u(1), 'dismiss');
-- A comment under a post that its author can no longer read.
select pg_temp.be(2); insert into public.post_comments(post_id, user_id, text) values (pg_temp.post('run'), pg_temp.u(2), 'rude');
select pg_temp.be(1); select public.social_report('comment', (select id from public.post_comments where text = 'rude'), 'other'); select public.social_block(pg_temp.u(2));
select pg_temp.be(5); select public.social_moderate('comment', (select id from public.post_comments where text = 'rude'), 'hide');
select pg_temp.be(2); select pg_temp.ok(exists (select 1 from jsonb_array_elements(public.social_notifications()) n where n->>'type' = 'moderation_hidden' and n->'payload'->>'message' like 'Your comment was hidden. Reason: it breaks our rules.%'), 'the author of a comment hears it too');
select pg_temp.be(1); select public.social_block(pg_temp.u(2), false);

-- ===== 5. Old reports
reset role;
select pg_temp.ok(social.report_retention() = interval '1 year', 'one year');
select pg_temp.be(2); select public.social_report('post', pg_temp.post('run'), 'spam'); reset role;
update social.reports set created_at = now() - interval '3 years', handled_at = now() - social.report_retention() + interval '1 day' where status <> 'open'; update social.reports set created_at = now() - interval '3 years' where status = 'open';
create temp table before_purge as select count(*) as n from social.reports; grant select on before_purge to public;
set local role service_role; select pg_temp.ok(public.progressa_purge_reports() = 0, 'not yet'); reset role;
update social.reports set handled_at = now() - social.report_retention() - interval '1 day' where status <> 'open';
set local role service_role; select pg_temp.ok(public.progressa_purge_reports() = (select n - 1 from before_purge), 'handled ones go'); reset role;
select pg_temp.ok((select count(*) = 1 and bool_and(status = 'open') from social.reports) and exists (select 1 from public.post_comments where text = 'rude' and hidden_at is not null), 'open ones stay, and what was hidden stays hidden');

-- ===== 6. Words
select pg_temp.be(1);
select pg_temp.ok(pg_temp.refused(format('insert into public.posts(author_id, type, text) values (pg_temp.u(1), ''post'', %L)', t), t) like 'The word "%" is not allowed here. Change it and try again', 'the sentence for ' || t)
  from unnest(array['what a RETARD', 'hoer', '(hoer!)', 'hóer', E'line\nhoer\nline', 'jij_hoer', 'just kill   yourself.', 'Kankerlijer']) t;
insert into public.posts(author_id, type, text) select pg_temp.u(1), 'post', t from unnest(array['Snatch and clean & jerk PR', 'KWF run against kanker', 'Homo sapiens', 'Hoera, hoeren-sloot niet', 'Tight glutes, ass to grass, sexy squat', 'Dick and Fanny did cocky dips', 'Retardation force training', 'shit, fuck yes 100 kg', 'De kut is op', 'Kike ran with us', 'Ik flikker zo van de fiets', 'whoresome']) t where t !~ 'hoeren';
select pg_temp.refused('insert into public.posts(author_id, type, rich_delta) values (pg_temp.u(1), ''post'', ''[{"insert":"a\nhoer"}]'')', 'in rich text');
select pg_temp.refused('insert into public.post_comments(post_id, user_id, text) values (pg_temp.post(''run''), pg_temp.u(1), ''slut'')', 'in a comment');
select pg_temp.refused('select public.social_create_post(''slut'')', 'through the function'); select pg_temp.refused('update public.posts set text = ''slut'' where text = ''run''', 'in an edit');
select pg_temp.refused('select public.create_workout_share_post(pg_temp.u(9), ''Hoer day'', ''[]'')', 'in a title'); select pg_temp.refused('select public.create_workout_share_post(pg_temp.u(9), ''x'', ''[{"exercise_name":"hoer"}]'')', 'in an exercise');
select pg_temp.ok(pg_temp.refused('update public.profiles set full_name = ''Ann Hoer'' where user_id = pg_temp.u(1)', 'in a name') = 'The word "hoer" is not allowed in a name. Choose another one', 'the sentence for a name');
select pg_temp.refused('insert into public.profiles(user_id, full_name) values (pg_temp.u(1), ''Slut'') on conflict (user_id) do update set full_name = excluded.full_name', 'in a name, by upsert');
select pg_temp.refused('update public.profiles set handle = ''big_slut'' where user_id = pg_temp.u(1)', 'in a handle');
select pg_temp.refused('select * from social.blocked_words', 'read the list'); select pg_temp.refused('delete from social.blocked_words', 'change the list');
-- What was there before does not get in the way of something else.
reset role; insert into social.blocked_words values ('ann', 'en'), ('run', 'en');
select pg_temp.refused('insert into social.blocked_words values (''Two  Words'', ''en'')', 'a word that would never match');
select pg_temp.be(1); update public.profiles set country = 'DE' where user_id = pg_temp.u(1);
insert into public.profiles(user_id, full_name, country) values (pg_temp.u(1), 'Ann', 'FR') on conflict (user_id) do update set full_name = excluded.full_name, country = excluded.country;
update public.posts set visibility = 'friends' where text = 'run';
select pg_temp.ok((select country from public.profiles where user_id = pg_temp.u(1)) = 'FR', 'an old name does not stop a save');
select pg_temp.be(null); reset role; insert into auth.users(id) values (pg_temp.u(6)); update public.profiles set full_name = 'Slut' where user_id = pg_temp.u(6);
select pg_temp.ok((select full_name is null from public.profiles where user_id = pg_temp.u(6)), 'signing up goes on, without that name');

-- ===== Rights
select pg_temp.ok(not exists (select 1 from pg_proc p where pronamespace = 'public'::regnamespace and prosecdef and has_function_privilege('anon', oid, 'execute')), 'no function with owner rights for anon');
select pg_temp.ok(not has_table_privilege(r, 'social.' || t, 'select, insert, update, delete, truncate'), r || ' has no rights on ' || t) from unnest(array['anon', 'authenticated']) r, unnest(array['unused_photos', 'blocked_words', 'reports']) t;
select pg_temp.ok(has_function_privilege('authenticated', 'public.get_posts_workout_live_data(uuid[])', 'execute') and has_function_privilege('authenticated', 'public.search_users(text, integer)', 'execute'), 'the old app keeps its functions');
select 'progressa social safety: all checks passed' as result;
rollback;
