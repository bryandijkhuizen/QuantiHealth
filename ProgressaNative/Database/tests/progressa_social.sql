-- Run after progressa_social_fixture.sql and 20270102_progressa_social.sql, on a disposable cluster.
-- 1 Ann, 2 Ben and 4 Dee are public, 3 Cas is private, 5 is an admin.
begin;
create function pg_temp.u(n int) returns uuid language sql as $$ select ('00000000-0000-4000-8000-00000000000' || n)::uuid $$;
create function pg_temp.be(n int) returns void language plpgsql as $$ begin
  execute 'reset role'; perform set_config('test.user_id', coalesce(pg_temp.u(n)::text, ''), true);
  execute case when n is null then 'set local role anon' else 'set local role authenticated' end; end $$;
create function pg_temp.ok(good boolean, what text) returns void language plpgsql as $$ begin
  if good is not true then raise exception 'FAILED: %', what; end if; end $$;
create function pg_temp.fails(sql text, what text) returns void language plpgsql as $$ begin
  begin execute sql; exception when others then return; end; raise exception 'FAILED, was allowed: %', what; end $$;
create function pg_temp.changed(sql text) returns int language plpgsql as $$ declare n int; begin execute sql; get diagnostics n = row_count; return n; end $$;
create function pg_temp.told(n int, kind text) returns bigint language sql security definer as $$ select count(*) from public.notifications where user_id = pg_temp.u(n) and type = kind $$;
create function pg_temp.ids(list jsonb, key text default 'id') returns text[] language sql as $$ select coalesce(array_agg(e->>key), '{}') from jsonb_array_elements(list) e $$;
grant execute on all functions in schema pg_temp to public;
create temp table v(name text primary key, id uuid); grant all on v to public;
create function pg_temp.id(n text) returns uuid language sql as $$ select id from v where name = n $$;
grant execute on function pg_temp.id(text) to public;

-- Existing accounts keep their setting; a kind that was off stays off for what is split from it.
select pg_temp.ok((select array_agg(profile_visibility order by user_id) from public.profiles) = array['public','public','private','public','public'], 'existing accounts keep their setting');
select pg_temp.ok((select not push_replies and not push_mentions and push_follow_requests from public.notification_prefs), 'split preferences follow the old one');

-- New accounts are private; under 16 as soon as the birth date says so, also through an upsert.
insert into auth.users(id) values (pg_temp.u(6)), (pg_temp.u(7));
select pg_temp.ok((select profile_visibility from public.profiles where user_id = pg_temp.u(6)) = 'private', 'a new account is private');
select pg_temp.be(7);
insert into public.profiles(user_id, full_name, birthdate, profile_visibility) values (pg_temp.u(7), 'Kid', current_date - 5000, 'public')
  on conflict (user_id) do update set full_name = excluded.full_name, birthdate = excluded.birthdate, profile_visibility = excluded.profile_visibility;
select pg_temp.ok((select profile_visibility from public.profiles where user_id = pg_temp.u(7)) = 'private', 'under 16 starts private');
insert into public.profiles(user_id, birthdate, profile_visibility) values (pg_temp.u(7), current_date - 5000, 'public')
  on conflict (user_id) do update set birthdate = excluded.birthdate, profile_visibility = excluded.profile_visibility;
select pg_temp.ok((select profile_visibility from public.profiles where user_id = pg_temp.u(7)) = 'public', 'but it is a default: a later choice counts');
select pg_temp.be(1);
select pg_temp.ok(not pg_temp.u(7)::text = any(pg_temp.ids(public.social_people('suggestions'), 'user_id')), 'under 16 is not suggested to others');

-- Without signing in there is nothing.
select pg_temp.be(null);
select pg_temp.fails('select * from public.' || t, 'anon reads ' || t) from unnest(array['posts','post_workout_shares','post_comments','post_likes','post_comment_likes','profile_follows','notifications','public_profiles','post_comment_counts','push_devices','push_tokens']) t;
select pg_temp.fails('select public.create_notification(pg_temp.u(1), pg_temp.u(2), ''x'')', 'anon notifies');
select pg_temp.fails('select * from public.list_feed_posts_recent()', 'anon reads the feed');
select pg_temp.fails('select public.social_feed(''recent'')', 'anon reads the new feed');
reset role;
select pg_temp.ok(not exists (select 1 from pg_proc p where pronamespace = 'public'::regnamespace and prosecdef and has_function_privilege('anon', oid, 'execute')), 'no function with owner rights for anon');
select pg_temp.ok(has_function_privilege('authenticated', 'public.start_routine(uuid)', 'execute'), 'signed-in users keep the other functions');
select pg_temp.ok(not has_function_privilege('authenticated', 'public.progressa_claim_pushes(integer)', 'execute')
  and not has_function_privilege('authenticated', 'public.notify_post_like()', 'execute')
  and not has_table_privilege('authenticated', 'social.reports', 'select'), 'server and trigger functions are closed');

select pg_temp.ok(not has_table_privilege(r, 'public.admins', 'select, insert, update, delete, truncate'), 'admins is closed for ' || r) from unnest(array['anon', 'authenticated']) r;
select pg_temp.ok(not has_function_privilege('authenticated', 'social.is_moderator(uuid)', 'execute'), 'nobody can ask who is an admin');

-- Following. Cas is private: a request, never an approval by the follower.
select pg_temp.be(1);
select pg_temp.fails('insert into public.profile_follows(follower_id, following_id, status) values (pg_temp.u(1), pg_temp.u(3), ''accepted'')', 'approve yourself');
select pg_temp.fails('insert into public.profile_follows(follower_id, following_id) values (pg_temp.u(2), pg_temp.u(3))', 'follow as someone else');
select pg_temp.ok((select status from public.request_follow(pg_temp.u(3))) = 'requested', 'private account: a request');
select pg_temp.ok(pg_temp.changed('update public.profile_follows set status = ''accepted''') = 0, 'the follower cannot approve');
select * from public.request_follow(pg_temp.u(3)) \gset again_
select pg_temp.ok(pg_temp.told(3, 'follow_request') = 1, 'asking twice notifies once');
select pg_temp.ok((public.social_status()->>'requests')::int = 0 and pg_temp.ids(public.social_people('outgoing'), 'user_id') = array[pg_temp.u(3)::text], 'outgoing request');
select pg_temp.ok((select status from public.request_follow(pg_temp.u(2))) = 'accepted' and pg_temp.told(2, 'follow_accepted') = 1, 'public account: at once');
select pg_temp.be(3);
insert into public.posts(author_id, type, text, visibility) values (pg_temp.u(3), 'post', 'cas public', 'public'), (pg_temp.u(3), 'post', 'cas friends', 'friends'), (pg_temp.u(3), 'post', 'cas private', 'private');
insert into v select replace(text, 'cas ', 'cas_'), id from public.posts where author_id = pg_temp.u(3);
insert into public.post_workout_shares select id, gen_random_uuid(), 'Push', '[]' from v;
insert into public.post_comments(post_id, user_id, text) select id, pg_temp.u(3), 'note' from v;
insert into public.post_likes(post_id, user_id) select id, pg_temp.u(3) from v;
insert into public.post_comment_likes(comment_id, user_id) select id, pg_temp.u(3) from public.post_comments;

create function pg_temp.sees(names text[]) returns void language plpgsql as $$
declare wanted uuid[] := (select coalesce(array_agg(id order by id), '{}') from v where name = any(names)); t text; got uuid[]; who text := auth.uid()::text;
begin
  foreach t in array array['select id from public.posts', 'select post_id from public.post_workout_shares', 'select distinct post_id from public.post_comments',
    'select post_id from public.post_likes', 'select distinct c.post_id from public.post_comment_likes l join public.post_comments c on c.id = l.comment_id',
    'select post_id from public.post_comment_counts', 'select id from public.list_feed_posts_recent()', 'select id from public.list_feed_posts_popular()',
    'select id from public.list_posts_for_public_profile(pg_temp.u(3), 30)', 'select id from public.list_posts_for_profile(pg_temp.u(3))',
    'select (e->>''id'')::uuid from jsonb_array_elements(public.social_feed(''recent'')) e', 'select (e->>''id'')::uuid from jsonb_array_elements(public.social_feed(''popular'')) e',
    'select (e->>''id'')::uuid from jsonb_array_elements(public.social_profile_posts(pg_temp.u(3))) e',
    'select id from v where public.social_post(id) is not null', 'select id from v where public.social_comments(id) <> ''[]''',
    'select id from v where exists (select 1 from public.list_post_likers(id))']
  loop
    execute 'select coalesce(array_agg(x order by x), ''{}'') from (' || t || ') q(x) where x in (select id from v where name like ''cas%'')' into got;
    if got is distinct from wanted then raise exception 'FAILED: % sees % of % by: %', who, cardinality(got), names, t; end if;
  end loop;
end $$;
grant execute on function pg_temp.sees(text[]) to public;
select pg_temp.sees(array['cas_public','cas_friends','cas_private']);
select pg_temp.be(1); select pg_temp.sees('{}');
select pg_temp.ok((public.social_profile(pg_temp.u(3))->>'can_view') = 'false' and public.social_people('followers', p_user_id => pg_temp.u(3)) = '[]', 'a private profile is closed');
select pg_temp.fails(format('insert into public.post_likes values (%L, pg_temp.u(1))', pg_temp.id('cas_public')), 'like what you cannot see');
select pg_temp.fails(format('insert into public.post_comments(post_id, user_id, text) values (%L, pg_temp.u(1), ''hi'')', pg_temp.id('cas_public')), 'comment on what you cannot see');
select pg_temp.be(3);
select public.respond_follow_request(pg_temp.u(1), 'accept');
select pg_temp.ok(public.social_people('incoming') = '[]', 'the request is handled');
select pg_temp.be(1); select pg_temp.sees(array['cas_public']);
select pg_temp.ok(pg_temp.told(1, 'follow_approved') = 1, 'told that it was approved');
select pg_temp.ok((select status from public.request_follow(pg_temp.u(3))) = 'accepted', 'asking again does not undo an approval');
select pg_temp.ok((select count(*) from public.list_feed_posts_following()) = 1 and (select count(*) from public.list_following_feed_posts()) = 1
  and jsonb_array_length(public.social_feed('following')) = 1, 'the following feeds have no private posts');
select pg_temp.be(3); select status from public.request_follow(pg_temp.u(1)) \gset back_
select pg_temp.ok(pg_temp.ids(public.social_people('friends'), 'user_id') = array[pg_temp.u(1)::text], 'following each other makes friends');
select pg_temp.be(1); select pg_temp.sees(array['cas_public','cas_friends']);
select pg_temp.ok((select is_friend and not is_locked from public.get_profile_card(pg_temp.u(3))), 'the old profile card works');
select pg_temp.be(2); select pg_temp.sees('{}');

-- What a client may not write.
select pg_temp.be(1);
insert into public.posts(author_id, type, text, created_at, hidden_at) values (pg_temp.u(1), 'post', 'hello @BEN and @cas, mail x@dee.nl @nobody_here', now() + interval '1 year', now()) returning id \gset ann_
insert into v values ('ann', :'ann_id');
select pg_temp.ok((select created_at <= now() and hidden_at is null from public.posts where id = pg_temp.id('ann')), 'no future date, not hidden');
select pg_temp.ok(pg_temp.told(2, 'mention') = 1 and pg_temp.told(3, 'mention') = 1 and pg_temp.told(4, 'mention') = 0, 'mentions, not mail addresses');
update public.posts set text = 'hello @ben and @dee', author_id = pg_temp.u(2) where id = pg_temp.id('ann');
select pg_temp.ok(pg_temp.told(2, 'mention') = 1 and pg_temp.told(4, 'mention') = 1, 'an edit tells only who is new');
select pg_temp.ok((select author_id from public.posts where id = pg_temp.id('ann')) = pg_temp.u(1), 'a post cannot change hands');
select pg_temp.fails('insert into public.posts(author_id, type, photo_path) values (pg_temp.u(1), ''post'', pg_temp.u(2) || ''/x.jpg'')', 'another person''s photo');
select pg_temp.fails('insert into public.posts(author_id, type, text) values (pg_temp.u(2), ''post'', ''as ben'')', 'post as someone else');
select public.create_notification(pg_temp.u(2), pg_temp.u(1), 'post_like'); select public.create_notification(pg_temp.u(2), pg_temp.u(4), 'news');
select public.create_notification(pg_temp.u(1), null, 'health_import', '{"a":1}');
select pg_temp.ok(pg_temp.told(2, 'post_like') = 0 and pg_temp.told(2, 'news') = 0 and pg_temp.told(1, 'health_import') = 1, 'only a notification for yourself');

-- Comments: threads, replies, who is told.
select pg_temp.be(2);
insert into public.post_comments(post_id, user_id, text) values (pg_temp.id('ann'), pg_temp.u(2), 'nice') returning id \gset c1_
insert into v values ('c1', :'c1_id');
insert into public.post_likes(post_id, user_id) values (pg_temp.id('ann'), pg_temp.u(2)) on conflict do nothing;
insert into public.post_likes(post_id, user_id) values (pg_temp.id('ann'), pg_temp.u(2)) on conflict do nothing;
select pg_temp.ok(pg_temp.told(1, 'post_comment') = 1 and pg_temp.told(1, 'post_like') = 1, 'the author is told once');
select pg_temp.be(1);
insert into public.post_comments(post_id, user_id, text, parent_comment_id) values (pg_temp.id('ann'), pg_temp.u(1), 'thanks @ben', pg_temp.id('c1'));
insert into public.post_comment_likes(comment_id, user_id) values (pg_temp.id('c1'), pg_temp.u(1));
select pg_temp.ok(pg_temp.told(2, 'comment_reply') = 1 and pg_temp.told(2, 'mention') = 1 and pg_temp.told(2, 'comment_like') = 1 and pg_temp.told(1, 'comment_reply') = 0, 'a reply is one notification');
select pg_temp.fails(format('insert into public.post_comments(post_id, user_id, text, parent_comment_id) values (%L, pg_temp.u(1), ''x'', %L)', pg_temp.id('cas_public'), pg_temp.id('c1')), 'reply under another post');
delete from public.post_comment_likes; select pg_temp.ok(pg_temp.told(2, 'comment_like') = 0, 'a like taken back is forgotten');
select pg_temp.ok((select jsonb_agg(e->'like_count') from jsonb_array_elements(public.social_comments(pg_temp.id('ann'))) e) = '[0, 0]', 'two comments');
select pg_temp.ok(pg_temp.changed('update public.post_comments set text = ''mine'' where user_id <> auth.uid()') = 0, 'only your own comment can be edited');

-- Paging gives every post once.
select pg_temp.be(4);
insert into public.posts(author_id, type, text) select pg_temp.u(4), 'post', 'p' || n from generate_series(1, 25) n;
do $$ declare page jsonb; seen text[] := '{}'; at timestamptz; last uuid; begin
  loop page := public.social_feed('recent', at, last, 0, 10); exit when page = '[]'; seen := seen || pg_temp.ids(page);
    at := (page->-1->>'created_at')::timestamptz; last := (page->-1->>'id')::uuid; end loop;
  perform pg_temp.ok(cardinality(seen) = 26 and (select count(distinct x) from unnest(seen) x) = 26, 'paging');
end $$;
select pg_temp.fails('select public.social_create_post(''  '')', 'an empty post');

-- Sharing a workout: your own only, and the live data never shows someone else's.
reset role; insert into public.workouts(id, user_id, title) values (pg_temp.u(8), pg_temp.u(2), 'Legs'), (pg_temp.u(9), pg_temp.u(2), 'Empty');
insert into public.exercises(id, name) values (pg_temp.u(8), 'Squat'); insert into public.sets(workout_id, exercise_id, weight_kg, reps) values (pg_temp.u(8), pg_temp.u(8), 100, 5);
select pg_temp.be(2);
select pg_temp.ok((public.social_create_post('leg day', 'public', pg_temp.u(2) || '/a.jpg', pg_temp.u(8))) @> '{"type":"workout_share","workout_title":"Legs","workout_snapshot":[{"exercise_name":"Squat"}]}', 'share a workout with a photo');
insert into v select 'legs', id from public.posts where type = 'workout_share';
select pg_temp.fails('select public.social_create_post(null, ''public'', null, pg_temp.u(9))', 'an empty workout');
select pg_temp.be(4);
select pg_temp.fails('select public.social_create_post(null, ''public'', null, pg_temp.u(8))', 'share someone else''s workout');
insert into public.post_workout_shares select id, pg_temp.u(8), 'x', '[]' from public.posts where text = 'p1';
select pg_temp.ok((select count(*) from public.get_posts_workout_live_data((select array_agg(id) from public.posts))) = 1, 'live data only of the author''s own workout');

-- Photos.
reset role; insert into storage.objects(bucket_id, name) values ('post-photos', pg_temp.u(2) || '/a.jpg'), ('post-photos', pg_temp.u(2) || '/unused.jpg'), ('avatars', pg_temp.u(2) || '/me.jpg');
select pg_temp.be(1); select pg_temp.ok((select count(*) from storage.objects) = 2, 'the photo of a post you may see, and avatars');
select pg_temp.fails('insert into storage.objects(bucket_id, name) values (''post-photos'', pg_temp.u(2) || ''/b.jpg'')', 'upload in someone''s folder');
select pg_temp.be(null); select pg_temp.ok((select count(*) from storage.objects) = 0, 'no file without signing in');

-- Muting: one way, and it does not show.
select pg_temp.be(1); select public.social_mute(pg_temp.u(4));
select pg_temp.ok((select count(*) from public.list_feed_posts_recent(null, 100) where author_id = pg_temp.u(4)) = 0 and not public.social_feed('recent', p_lim => 50)::text like '%"p1"%', 'muted: not in the feeds');
select pg_temp.ok(jsonb_array_length(public.social_profile_posts(pg_temp.u(4))) = 20, 'muted: the profile still opens');
select pg_temp.be(4); insert into public.post_likes values (pg_temp.id('ann'), pg_temp.u(4)); select pg_temp.ok(pg_temp.told(1, 'post_like') = 1, 'muted: no notification');

-- Blocking: both ways, everywhere.
select pg_temp.be(1); select public.social_block(pg_temp.u(2));
create function pg_temp.no_trace(me int, other int) returns void language plpgsql as $$
declare o uuid := pg_temp.u(other); t text; n int; begin
  perform pg_temp.be(me);
  foreach t in array array['select 1 from public.posts where author_id = $1', 'select 1 from public.post_comments where user_id = $1', 'select 1 from public.post_likes where user_id = $1',
    'select 1 from public.profile_follows where $1 in (follower_id, following_id)', 'select 1 from public.notifications where actor_id = $1', 'select 1 from public.public_profiles where user_id = $1',
    'select 1 from public.list_feed_posts_recent(null, 100) where author_id = $1', 'select 1 from public.list_feed_posts_popular(null, 100) where author_id = $1', 'select 1 from public.list_feed_posts() where author_id = $1',
    'select 1 from public.feed_posts(100) where author_id = $1', 'select 1 from public.list_posts_for_public_profile($1, 9)', 'select 1 from public.list_posts_for_profile($1)', 'select 1 from public.get_profile_view($1)',
    'select 1 from public.search_users(''n'') where user_id = $1', 'select 1 from public.suggest_users(99) where user_id = $1', 'select 1 from public.profiles_by_ids(array[$1::text])', 'select 1 from public.list_notifications_inbox() where actor_id = $1',
    'select 1 from public.list_post_likers(pg_temp.id(''ann'')) where user_id = $1', 'select 1 from public.follow_stats($1) where followers_count + following_count > 0 or can_open_lists',
    'select 1 where public.can_view_profile($1)', 'select 1 where public.social_feed(''recent'', p_lim => 50)::text like ''%"author_id": "'' || $1 || ''"%''', 'select 1 where public.social_people(''search'', ''n'')::text like ''%'' || $1 || ''%''',
    'select 1 where public.social_profile_posts($1) <> ''[]''', 'select 1 where public.social_comments(pg_temp.id(''ann''))::text like ''%"user_id": "'' || $1 || ''"%''', 'select 1 where public.social_notifications()::text like ''%'' || $1 || ''%''',
    'select 1 from storage.objects where bucket_id = ''post-photos'' and name like $1 || ''%''']
  loop execute 'select count(*) from (' || t || ') q' into n using o; if n <> 0 then raise exception 'FAILED: % still finds % with: %', me, other, t; end if; end loop;
  perform pg_temp.fails(format('select public.request_follow(%L)', o), 'follow across a block');
  perform pg_temp.fails(format('insert into public.profile_follows(follower_id, following_id) values (pg_temp.u(%s), %L)', me, o), 'follow across a block, directly');
end $$;
grant execute on function pg_temp.no_trace(int, int) to public;
select pg_temp.no_trace(1, 2); select pg_temp.no_trace(2, 1);
select pg_temp.fails(format('insert into public.post_likes values (%L, pg_temp.u(2))', pg_temp.id('ann')), 'like across a block');
select pg_temp.fails(format('insert into public.post_comments(post_id, user_id, text) values (%L, pg_temp.u(2), ''x'')', pg_temp.id('ann')), 'comment across a block');
select pg_temp.ok(public.social_profile(pg_temp.u(1)) is null and public.social_people('blocked') = '[]', 'who is blocked is not told');
select pg_temp.ok((public.social_post(pg_temp.id('legs'))) is not null, 'own posts stay');
-- Two blocked people under the post of a third do not meet either.
select pg_temp.be(4); insert into public.post_comments(post_id, user_id, text) select id, pg_temp.u(4), 'third' from public.posts where text = 'p2';
insert into v select 'p2', id from public.posts where text = 'p2';
select pg_temp.be(2); insert into public.post_comments(post_id, user_id, text) values (pg_temp.id('p2'), pg_temp.u(2), 'from ben @ann') returning id \gset c2_
select pg_temp.be(1); select pg_temp.ok(jsonb_array_length(public.social_comments(pg_temp.id('p2'))) = 1 and (public.social_post(pg_temp.id('p2'))->>'comments_count') = '1' and pg_temp.told(1, 'mention') = 0, 'no comment, count or mention across a block');
select pg_temp.fails(format('insert into public.post_comments(post_id, user_id, text, parent_comment_id) values (%L, pg_temp.u(1), ''x'', %L)', pg_temp.id('p2'), :'c2_id'), 'answer across a block');
select pg_temp.ok((public.social_profile(pg_temp.u(2))->>'blocked')::boolean and pg_temp.ids(public.social_people('blocked'), 'user_id') = array[pg_temp.u(2)::text], 'the blocker can find and undo it');
select public.social_block(pg_temp.u(2), false);
select pg_temp.ok(public.social_profile(p_handle => '@Ben')->>'follow_status' = 'none' and (select count(*) from public.posts where author_id = pg_temp.u(2)) = 1, 'unblocked: visible, no longer followed');

-- Reports.
select pg_temp.fails(format('select public.social_report(''post'', %L, ''spam'')', pg_temp.id('cas_private')), 'report what you cannot see');
select pg_temp.fails('select public.social_report(''user'', pg_temp.u(1), ''spam'')', 'report yourself');
select public.social_report('post', pg_temp.id('p2'), 'spam', 'ads'); select public.social_report('post', pg_temp.id('p2'), 'spam');
select public.social_report('comment', :'c2_id', 'hate'); select public.social_report('user', pg_temp.u(4), 'other');
select pg_temp.fails('select public.social_reports()', 'read the reports'); select pg_temp.fails(format('select public.social_moderate(''post'', %L, ''hide'')', pg_temp.id('p2')), 'moderate');
select pg_temp.ok(not (public.social_status()->>'moderator')::boolean, 'not an admin');
select pg_temp.be(5);
select pg_temp.ok((public.social_status()->>'open_reports') = '3' and pg_temp.told(5, 'moderation_report') = 3 and jsonb_array_length(public.social_reports()) = 3, 'the admin sees them');
select public.social_moderate('post', pg_temp.id('p2'), 'hide');
select pg_temp.be(1); select pg_temp.ok(public.social_post(pg_temp.id('p2')) is null and not exists (select 1 from public.posts where id = pg_temp.id('p2')), 'a hidden post is gone');
select pg_temp.be(4); select pg_temp.ok((public.social_post(pg_temp.id('p2'))->>'hidden')::boolean, 'its author sees that it is hidden');
update public.posts set hidden_at = null where id = pg_temp.id('p2'); select pg_temp.ok((select hidden_at is not null from public.posts where id = pg_temp.id('p2')), 'and cannot undo it');
select pg_temp.be(5); select public.social_moderate('post', pg_temp.id('p2'), 'dismiss'); select public.social_moderate('user', pg_temp.u(4), 'hide');
select pg_temp.no_trace(1, 4);
select pg_temp.be(4); select pg_temp.fails('select public.social_create_post(''still here'')', 'a hidden user posts');
select pg_temp.be(5); select public.social_moderate('user', pg_temp.u(4), 'dismiss');
select pg_temp.be(1); select pg_temp.ok(public.social_post(pg_temp.id('p2')) is not null, 'dismissed: everything is back');

-- Notifications: own row, only read and handled.
select public.social_mark_read();
select pg_temp.ok((public.social_status()->>'unread') = '0', 'all read');
select pg_temp.be(4); select pg_temp.ok((public.social_status()->>'unread')::int > 0, 'for one person only');
update public.notifications set type = 'x', read_at = now(); select pg_temp.ok(not exists (select 1 from public.notifications where type = 'x' or read_at is null), 'only read_at changes');

-- Push: per kind, one claim at a time, a phone belongs to one person.
select pg_temp.fails('select public.social_register_push(''fcm:abc'', ''production'')', 'a Firebase token');
select public.social_register_push(repeat('A', 64), 'production');
select pg_temp.be(1); select public.social_register_push(repeat('a', 64), 'sandbox'); select public.social_register_push(repeat('b', 64), 'production');
select pg_temp.fails('select public.progressa_claim_pushes()', 'claim as a user');
reset role; select pg_temp.ok((select count(*) from social.push_tokens where user_id = pg_temp.u(4)) = 0, 'the phone moved');
update public.notifications set pushed_at = now();
select pg_temp.be(2);
insert into public.post_comments(post_id, user_id, text) values (pg_temp.id('ann'), pg_temp.u(2), 'again'); delete from public.post_likes; insert into public.post_likes values (pg_temp.id('ann'), pg_temp.u(2));
reset role; insert into public.notification_prefs(user_id, push_likes) values (pg_temp.u(1), false);
set local role service_role; select set_config('test.user_id', '', true);
create temp table claimed as select * from public.progressa_claim_pushes();
select pg_temp.ok((select count(*) = 1 and bool_and(type = 'post_comment' and actor_name = 'Ben' and preview = 'again' and jsonb_array_length(devices) = 2 and unread = 2) from claimed), 'one push, likes are off');
select pg_temp.ok((select count(*) from public.progressa_claim_pushes()) = 0, 'claimed once');
reset role; update public.notifications set push_claimed_at = now() - interval '3 minutes' where push_claimed_at is not null; set local role service_role;
select pg_temp.ok((select count(*) from public.progressa_claim_pushes()) = 1, 'an unfinished claim comes back');
select public.progressa_finish_push(notification_id, true, array[repeat('b', 64)]) from claimed;
reset role; update public.notifications set push_claimed_at = null;
select pg_temp.ok((select count(*) from public.progressa_claim_pushes()) = 0 and (select count(*) from social.push_tokens) = 1, 'done, and the dead phone is gone');
select pg_temp.ok((select count(*) from net.calls) = 0, 'nothing went to the old project');

-- Deleting an account leaves nothing.
select pg_temp.be(2); select public.social_block(pg_temp.u(3)); select public.social_mute(pg_temp.u(4)); select public.social_report('user', pg_temp.u(4), 'spam');
reset role; delete from auth.users where id = pg_temp.u(2);
select pg_temp.ok(not exists (select 1 from social.blocks) and not exists (select 1 from social.mutes where muter_id = pg_temp.u(2)) and not exists (select 1 from social.reports where reported_id = pg_temp.u(2)), 'gone with the account');
select 'progressa social: all checks passed' as result;
rollback;
