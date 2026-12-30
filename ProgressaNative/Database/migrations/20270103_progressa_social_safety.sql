-- Progressa social: privacy and safety on top of 20270102_progressa_social.sql. See "Social" in
-- ../README.md for the dry run.
--   1. Heart rate, calories, place and route of a shared workout are for its author only.
--   2. A photo that no post uses is handed to the server, which deletes it through the storage API.
--   3. The country is shown only to who may open the profile.
--   4. After a decision on a report the author hears what and why, and can ask to look again; the
--      person who reported hears that it was handled. Nobody hears who reported.
--   5. Handled reports go after social.report_retention().
--   6. Words that are not allowed in posts, comments, shared workouts and names.
begin;
set local lock_timeout = '5s';
set local role postgres;

-- ===== The two periods, each in one place

create function social.report_retention() returns interval language sql immutable set search_path = '' as $$ select interval '1 year' $$;
-- Long enough to finish a post on a slow connection.
create function social.unused_photo_wait() returns interval language sql immutable set search_path = '' as $$ select interval '1 hour' $$;

-- ===== 1. Health data

-- The same JSON with those values empty. The fields stay, so the old app reads it as before. It
-- also looks inside a JSON text, which is how the old app stored it.
create function social.without_health(p_value jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare inner_value jsonb;
begin
  case jsonb_typeof(p_value)
    when 'object' then
      return (select coalesce(jsonb_object_agg(e.key, case
          when lower(replace(e.key, '_', '')) ~ '(heartrate|calorie|kcal|energy|location|route|latitude|longitude|coordinate|polyline|^lat$|^lng$|^lon$|^bpm$|^(avg|max|min)?hr$)' then 'null'::jsonb
          else social.without_health(e.value) end), '{}') from jsonb_each(p_value) e);
    when 'array' then
      return (select coalesce(jsonb_agg(social.without_health(e.value) order by e.ordinality), '[]') from jsonb_array_elements(p_value) with ordinality e);
    when 'string' then
      if ltrim(p_value #>> '{}') !~ '^[\[{"]' then return p_value; end if;
      begin inner_value := (p_value #>> '{}')::jsonb; exception when others then return p_value; end;
      return to_jsonb(social.without_health(inner_value)::text);
    else return p_value;
  end case;
end $$;

-- Every way to read a share, also straight from the table, gives the stored copy. So it is the copy
-- that has no health data. The author's own numbers stay in workout_health_metadata.
create function social.clean_share() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_table_name = 'posts' then new.rich_delta := social.without_health(new.rich_delta);
  else new.snapshot := social.without_health(new.snapshot); end if;
  return new;
end $$;
create trigger social_clean_share before insert or update of snapshot on public.post_workout_shares
  for each row execute function social.clean_share();
create trigger social_clean_share before insert or update of rich_delta on public.posts
  for each row when (new.rich_delta is not null) execute function social.clean_share();
update public.post_workout_shares set snapshot = snapshot where snapshot is distinct from social.without_health(snapshot);
update public.posts set rich_delta = rich_delta where rich_delta is distinct from social.without_health(rich_delta);

CREATE OR REPLACE FUNCTION public.get_posts_workout_live_data(p_post_ids uuid[])
 RETURNS TABLE(post_id uuid, live_data jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  RETURN QUERY
  SELECT
    p.id AS post_id,
    jsonb_build_object(
      'workoutId',          pws.workout_id,
      'workoutTitle',       w.title,
      'workout_created_at', w.created_at,
      'workoutCreatedAt',   w.created_at,
      -- Exercise groups (empty array for health imports)
      'groups', COALESCE((
        SELECT jsonb_agg(grp ORDER BY (grp->>'firstCreated'))
        FROM (
          SELECT
            jsonb_build_object(
              'exerciseName',    MAX(e.name),
              'exerciseBlockId', s.exercise_block_id::text,
              'firstCreated',    MIN(s.created_at)::text,
              'sets', jsonb_agg(
                jsonb_build_object(
                  'weightKg',  s.weight_kg,
                  'reps',      s.reps,
                  'createdAt', s.created_at
                ) ORDER BY s.created_at
              )
            ) AS grp
          FROM sets s
          JOIN exercises e ON e.id = s.exercise_id
          WHERE s.workout_id = w.id
          GROUP BY s.exercise_block_id
        ) sub
      ), '[]'::jsonb),
      -- Health-import fields. Heart rate, calories and place are for the author only.
      'activity_type',  hm.activity_type,
      'activityType',   hm.activity_type,
      'duration_secs',  hm.duration_secs,
      'calories',       CASE WHEN p.author_id = v_me THEN hm.calories END,
      'avg_heart_rate', CASE WHEN p.author_id = v_me THEN hm.avg_heart_rate END,
      'max_heart_rate', CASE WHEN p.author_id = v_me THEN hm.max_heart_rate END,
      'location',       CASE WHEN p.author_id = v_me THEN hm.location END,
      'distance_m',     hm.distance_m,
      'distanceM',      hm.distance_m,
      'route_points',   CASE WHEN p.author_id = v_me THEN hm.route_points END,
      'routePoints',    CASE WHEN p.author_id = v_me THEN hm.route_points END
    ) AS live_data
  FROM posts p
  JOIN post_workout_shares pws ON pws.post_id = p.id
  -- Only the author's own workout: the share row is written by the client.
  JOIN workouts w ON w.id = pws.workout_id AND w.user_id = p.author_id
  LEFT JOIN workout_health_metadata hm ON hm.workout_id = w.id
  WHERE p.id = ANY(p_post_ids)
    AND social.can_view_post(v_me, p.author_id, p.visibility, p.hidden_at);
END;
$function$;

-- ===== 2. Photos without a post

do $$ begin
  if not has_table_privilege('postgres', 'storage.objects', 'select') or not (select rolbypassrls from pg_roles where rolname = 'postgres') then
    raise exception 'progressa social: postgres cannot read storage.objects, so unused photos would never be found';
  end if;
end $$;

-- What the server was told to delete. A post can no longer use it.
create table social.unused_photos (
  path text primary key,
  claimed_at timestamptz not null default now()
);

create function social.photo_lock(p_path text) returns void language sql volatile set search_path = '' as $$
  select pg_advisory_xact_lock(hashtextextended('post-photos/' || p_path, 0));
$$;

-- For the server: photos to delete now. One that is still there after ten minutes is given again.
create function public.progressa_claim_unused_photos(p_limit integer default 50) returns setof text
language plpgsql volatile security definer set search_path = '' as $$
declare photo text;
begin
  delete from social.unused_photos u where u.claimed_at < now() - interval '7 days'
    and not exists (select 1 from storage.objects o where o.bucket_id = 'post-photos' and o.name = u.path);
  for photo in
    select o.name from storage.objects o
    where o.bucket_id = 'post-photos' and o.created_at < now() - social.unused_photo_wait()
      and not exists (select 1 from public.posts p where p.photo_path = o.name)
      and not exists (select 1 from social.unused_photos u where u.path = o.name and u.claimed_at > now() - interval '10 minutes')
    order by o.created_at limit least(greatest(coalesce(p_limit, 50), 1), 100)
  loop
    perform social.photo_lock(photo);
    -- Looks again: a post with this photo may have been waiting for the same lock.
    continue when exists (select 1 from public.posts p where p.photo_path = photo);
    insert into social.unused_photos (path) values (photo) on conflict (path) do update set claimed_at = now();
    return next photo;
  end loop;
end $$;

create function social.check_photo() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.photo_path is not distinct from old.photo_path then return new; end if;
  perform social.photo_lock(new.photo_path);
  if exists (select 1 from social.unused_photos where path = new.photo_path) then
    raise exception 'This photo is no longer there. Add it again';
  end if;
  return new;
end $$;
create trigger social_check_photo before insert or update of photo_path on public.posts
  for each row when (new.photo_path is not null) execute function social.check_photo();

-- ===== 3. Country

CREATE OR REPLACE FUNCTION public.list_followers(uid uuid, lim integer DEFAULT 200, off integer DEFAULT 0)
 RETURNS TABLE(user_id uuid, full_name text, handle text, country text, avatar_path text, profile_visibility text, discovery_visibility text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.can_view_profile(uid) then
    raise exception 'Not allowed';
  end if;
  return query
  select
    p.user_id,
    p.full_name,
    p.handle,
    case when social.can_view_profile(auth.uid(), p.user_id) then p.country end,
    p.avatar_path,
    p.profile_visibility,
    p.discovery_visibility
  from public.profile_follows f
  join public.profiles p on p.user_id = f.follower_id
  where f.following_id = uid
    and f.status = 'accepted'
    and not social.hidden_user(auth.uid(), f.follower_id)
    and lower(coalesce(p.discovery_visibility,'public')) = 'public'
  order by p.created_at desc
  limit greatest(coalesce(lim, 200), 1)
  offset greatest(coalesce(off, 0), 0);
end
$function$;

CREATE OR REPLACE FUNCTION public.list_following(uid uuid, lim integer DEFAULT 200, off integer DEFAULT 0)
 RETURNS TABLE(user_id uuid, full_name text, handle text, country text, avatar_path text, profile_visibility text, discovery_visibility text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.can_view_profile(uid) then
    raise exception 'Not allowed';
  end if;
  return query
  select
    p.user_id,
    p.full_name,
    p.handle,
    case when social.can_view_profile(auth.uid(), p.user_id) then p.country end,
    p.avatar_path,
    p.profile_visibility,
    p.discovery_visibility
  from public.profile_follows f
  join public.profiles p on p.user_id = f.following_id
  where f.follower_id = uid
    and f.status = 'accepted'
    and not social.hidden_user(auth.uid(), f.following_id)
    and lower(coalesce(p.discovery_visibility,'public')) = 'public'
  order by p.created_at desc
  limit greatest(coalesce(lim, 200), 1)
  offset greatest(coalesce(off, 0), 0);
end
$function$;

CREATE OR REPLACE FUNCTION public.profiles_by_ids(p_ids text[])
 RETURNS TABLE(user_id uuid, full_name text, country text, profile_visibility text, avatar_path text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    p.user_id,
    coalesce(p.full_name,'') as full_name,
    case when social.can_view_profile(auth.uid(), p.user_id) then p.country end,
    coalesce(p.profile_visibility,'public') as profile_visibility,
    p.avatar_path
  from public.profiles p
  where p.user_id::text = any(p_ids)
    and auth.uid() is not null and not social.hidden_user(auth.uid(), p.user_id);
$function$;

CREATE OR REPLACE FUNCTION public.search_users(q text, lim integer DEFAULT 30)
 RETURNS TABLE(user_id uuid, full_name text, handle text, country text, avatar_path text, profile_visibility text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- ✅ SECURITY: clamp q to 50 chars via CTE (sql language, no variable assignment)
  WITH safe_q AS (SELECT LEFT(TRIM(q), 50) AS v)
  SELECT
    p.user_id,
    p.full_name,
    p.handle,
    case when social.can_view_profile(auth.uid(), p.user_id) then p.country end,
    p.avatar_path,
    p.profile_visibility
  FROM public.profiles p, safe_q
  WHERE safe_q.v <> ''
    AND p.discovery_visibility = 'public'
    AND auth.uid() IS NOT NULL AND NOT social.hidden_user(auth.uid(), p.user_id)
    AND (
      p.full_name ILIKE ('%' || safe_q.v || '%')
      OR p.handle  ILIKE (safe_q.v || '%')
      OR p.handle  ILIKE ('%' || safe_q.v || '%')
    )
  ORDER BY
    CASE WHEN p.handle ILIKE (safe_q.v || '%') THEN 0 ELSE 1 END,
    p.created_at DESC
  LIMIT GREATEST(COALESCE(lim, 30), 1)
$function$;

CREATE OR REPLACE FUNCTION public.suggest_users(lim integer DEFAULT 30)
 RETURNS TABLE(user_id uuid, full_name text, handle text, country text, avatar_path text, profile_visibility text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    p.user_id,
    p.full_name,
    p.handle,
    case when social.can_view_profile(auth.uid(), p.user_id) then p.country end,
    p.avatar_path,
    p.profile_visibility
  from public.profiles p
  where p.discovery_visibility = 'public'
    and p.user_id <> auth.uid()
    and social.can_suggest(auth.uid(), p.user_id)
  order by random()
  limit greatest(coalesce(lim, 30), 1)
$function$;

-- ===== 4. What people hear about a decision

alter table social.reports add column appeal text check (char_length(appeal) <= 1000), add column appealed_at timestamptz;

create function social.reason_text(p_reason text) returns text language sql immutable set search_path = '' as $$
  select case p_reason when 'spam' then 'spam or misleading' when 'harassment' then 'bullying or harassment' when 'hate' then 'hate speech'
    when 'sexual' then 'nudity or sexual content' when 'violence' then 'violence or threats' when 'self_harm' then 'self-harm' else 'it breaks our rules' end;
$$;

create function social.tell_moderators(p_message text) returns void
language sql volatile security definer set search_path = '' as $$
  insert into public.notifications (user_id, type, payload)
  select a.user_id, 'moderation_report', jsonb_build_object('message', p_message) from public.admins a
  where exists (select 1 from auth.users u where u.id = a.user_id);
$$;

-- A client cannot make one of the new kinds for itself: an appeal starts from it.
create or replace function public.create_notification(p_user_id uuid, p_actor_id uuid, p_type text, p_payload jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if auth.uid() is not null and (p_user_id is distinct from auth.uid() or coalesce(p_actor_id, auth.uid()) <> auth.uid()
    or p_type in ('follow_request', 'follow_accepted', 'follow_approved', 'post_like', 'comment_like', 'post_comment', 'comment_reply', 'mention', 'moderation_report',
      'moderation_hidden', 'moderation_restored', 'report_handled')) then
    return;
  end if;
  insert into public.notifications (user_id, actor_id, type, payload)
  values (p_user_id, p_actor_id, p_type, coalesce(p_payload, '{}'::jsonb));
end $$;

-- As before, and now it tells the author and the people who reported.
create or replace function public.social_moderate(p_target_type text, p_target_id uuid, p_action text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := social.require_moderator();
  hide boolean := p_action = 'hide';
  thing text := case p_target_type when 'user' then 'account' else p_target_type end;
  was_hidden boolean;
  appealed boolean;
  why text;
  author uuid;
  on_post uuid;
  on_comment uuid;
  reporters uuid[];
  notice text;
begin
  if p_action is null or p_action not in ('hide', 'dismiss') then raise exception 'Unknown action: %', p_action; end if;
  select reported_id into author from social.reports where target_type = p_target_type and target_id = p_target_id limit 1;
  if author is null then raise exception 'Nobody reported this'; end if;

  if p_target_type = 'post' then
    select hidden_at is not null, id into was_hidden, on_post from public.posts where id = p_target_id for update;
    update public.posts set hidden_at = case when hide then coalesce(hidden_at, now()) end where id = p_target_id;
  elsif p_target_type = 'comment' then
    select hidden_at is not null, post_id, id into was_hidden, on_post, on_comment from public.post_comments where id = p_target_id for update;
    update public.post_comments set hidden_at = case when hide then coalesce(hidden_at, now()) end where id = p_target_id;
  else
    was_hidden := social.suspended(p_target_id);
    if hide then
      if social.is_moderator(p_target_id) then raise exception 'An admin cannot be hidden'; end if;
      insert into social.suspensions (user_id) values (p_target_id) on conflict do nothing;
    else
      delete from social.suspensions where user_id = p_target_id;
    end if;
  end if;

  select coalesce(bool_or(appealed_at is not null), false), array_agg(distinct reporter_id) filter (where reporter_id is not null and handled_at is null)
    into appealed, reporters from social.reports where target_type = p_target_type and target_id = p_target_id and status = 'open';
  select social.reason_text(reason) into why from social.reports where target_type = p_target_type and target_id = p_target_id
    group by reason order by count(*) filter (where status = 'open') desc, max(created_at) desc limit 1;
  update social.reports set status = case when hide then 'hidden' else 'dismissed' end, handled_at = now(), handled_by = me
    where target_type = p_target_type and target_id = p_target_id;

  -- The author. was_hidden is null when the post or comment is already gone.
  notice := case
    when hide and not was_hidden then format('Your %s was hidden. Reason: %s. You can ask us to look again.', thing, why)
    when hide and was_hidden and appealed then format('We looked at your %s again. It stays hidden. Reason: %s.', thing, why)
    when not hide and was_hidden then format('Your %s is visible again.', thing) end;
  if notice is not null then
    if not hide then
      delete from public.notifications where user_id = author and type = 'moderation_hidden' and payload->>'target_id' = p_target_id::text;
    end if;
    insert into public.notifications (user_id, type, post_id, comment_id, payload)
    values (author, case when hide then 'moderation_hidden' else 'moderation_restored' end, on_post, on_comment, jsonb_build_object(
      'message', notice, 'target_type', p_target_type, 'target_id', p_target_id, 'can_appeal', hide and not was_hidden));
  end if;

  -- Who reported, once. It does not lead to the post: that may be hidden for them now.
  insert into public.notifications (user_id, type, payload)
  select r, 'report_handled', jsonb_build_object('message', format('Thank you for your report. We looked at the %s and %s.', thing,
    case when hide then 'hid it' else 'decided that it can stay' end))
  from unnest(reporters) r;
end $$;

-- The author asks to look again, from the notification. Once per decision.
create function public.social_appeal(p_notification_id uuid, p_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := social.me();
  clean text := nullif(trim(p_text), '');
  about jsonb;
  report uuid;
begin
  if clean is null then raise exception 'Write why we should look again'; end if;
  if char_length(clean) > 1000 then raise exception 'This can have 1000 characters at most'; end if;
  update public.notifications set handled_at = now(), read_at = coalesce(read_at, now())
    where id = p_notification_id and user_id = me and type = 'moderation_hidden' and handled_at is null and payload->>'can_appeal' = 'true'
    returning payload into about;
  select id into report from social.reports
    where target_type = about->>'target_type' and target_id = (about->>'target_id')::uuid and reported_id = me
    order by status = 'open' desc, created_at desc limit 1;
  if report is null then raise exception 'You already asked, or this can no longer be changed'; end if;
  update social.reports set status = 'open', appeal = clean, appealed_at = now() where id = report;
  perform social.tell_moderators('Someone asks to look again at a decision');
end $$;

-- The list for admins, with what the author wrote among the details.
create or replace function public.social_reports(p_open boolean default true, p_offset integer default 0, p_lim integer default 50) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  perform social.require_moderator();
  select jsonb_agg(x.line order by x.latest desc) into result from (
    select max(r.created_at) as latest, jsonb_build_object(
      'target_type', r.target_type, 'target_id', r.target_id, 'status', max(r.status), 'latest_at', max(r.created_at),
      'reports', count(*), 'reasons', jsonb_agg(distinct r.reason),
      'details', coalesce(jsonb_agg('The author: ' || r.appeal order by r.appealed_at desc) filter (where r.appeal is not null), '[]')
        || coalesce(jsonb_agg(r.details order by r.created_at desc) filter (where r.details is not null), '[]'),
      'reported_text', (array_agg(r.reported_text order by r.created_at desc))[1],
      'current_text', case r.target_type when 'post' then (select text from public.posts where id = r.target_id)
        when 'comment' then (select text from public.post_comments where id = r.target_id) end,
      'gone', case r.target_type when 'post' then not exists (select 1 from public.posts where id = r.target_id)
        when 'comment' then not exists (select 1 from public.post_comments where id = r.target_id) else false end,
      'photo_path', case when r.target_type = 'post' then (select photo_path from public.posts where id = r.target_id) end,
      'user_id', r.reported_id, 'user_name', coalesce(nullif(trim(p.full_name), ''), 'User'), 'user_handle', p.handle,
      'user_avatar_path', nullif(trim(p.avatar_path), ''), 'user_suspended', social.suspended(r.reported_id)) as line
    from social.reports r left join public.profiles p on p.user_id = r.reported_id
    where (r.status = 'open') = coalesce(p_open, true)
    group by r.target_type, r.target_id, r.reported_id, p.full_name, p.handle, p.avatar_path
    order by 1 desc limit least(greatest(coalesce(p_lim, 50), 1), 100) offset greatest(coalesce(p_offset, 0), 0)) x;
  return coalesce(result, '[]');
end $$;

create or replace function social.wants_push(p_user uuid, p_type text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case
    when p_type in ('moderation_report', 'moderation_hidden', 'moderation_restored', 'report_handled') then true
    when p_type not in ('post_like', 'comment_like', 'post_comment', 'comment_reply', 'mention', 'follow_accepted', 'follow_request', 'follow_approved') then false
    else coalesce((select case p_type
        when 'post_like' then push_likes when 'comment_like' then push_likes
        when 'post_comment' then push_comments when 'comment_reply' then push_replies when 'mention' then push_mentions
        when 'follow_accepted' then push_new_followers else push_follow_requests end
      from public.notification_prefs where user_id = p_user), true) end;
$$;

-- ===== 5. Old reports

-- For the server. What was hidden stays hidden; the report and its copy of the text go.
create function public.progressa_purge_reports() returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare gone integer;
begin
  delete from social.reports where status <> 'open' and handled_at < now() - social.report_retention();
  get diagnostics gone = row_count;
  return gone;
end $$;

-- ===== 6. Words that are not allowed

-- Lower case, without accents, only letters and digits, one space between and around the words.
create function social.plain_words(p_text text) returns text language sql immutable set search_path = '' as $$
  select ' ' || trim(regexp_replace(regexp_replace(lower(normalize(coalesce(p_text, ''), NFKD)), '[' || chr(768) || '-' || chr(879) || ']', '', 'g'), '[^a-z0-9]+', ' ', 'g')) || ' ';
$$;

-- Change the list with insert and delete. Whole words only; a phrase works too. Leave out words that
-- are also a name, a sport term (snatch, jerk) or an illness: a report handles the rest.
create table social.blocked_words (
  word text primary key check (word <> '' and ' ' || word || ' ' = social.plain_words(word)),
  language text not null check (language in ('nl', 'en'))
);
insert into social.blocked_words (word, language)
select word, 'en' from unnest(array[
  'nigger', 'niggers', 'nigga', 'niggas', 'faggot', 'faggots', 'kikes', 'spic', 'spics', 'wetback', 'wetbacks', 'tranny', 'trannies',
  'retard', 'retards', 'retarded', 'cunt', 'cunts', 'whore', 'whores', 'slut', 'sluts', 'porn', 'porno', 'blowjob', 'blowjobs', 'dick pic', 'dick pics',
  'kys', 'kill yourself', 'kill your self', 'sieg heil', 'heil hitler', 'white power', 'gas the jews']) word
union all
select word, 'nl' from unnest(array[
  'nikker', 'nikkers', 'neger', 'negers', 'vieze flikker', 'kankerflikker', 'flikkers', 'kankerhomo', 'kankerjood', 'kankerjoden', 'kankerhoer', 'kankerlijer', 'kankerlijers',
  'kankerturk', 'kankermarokkaan', 'kutmarokkaan', 'kutmarokkanen', 'tyfushoer', 'teringhoer', 'hoer', 'hoeren', 'slet', 'sletten', 'mongooltje', 'pijpslet',
  'dickpic', 'dickpics', 'maak jezelf dood', 'maak je zelf dood', 'pleeg zelfmoord', 'joden aan het gas']) word;

create function social.blocked_word(p_text text) returns text
language sql stable security definer set search_path = '' as $$
  select w.word from social.blocked_words w, social.plain_words(p_text) t(words)
  where position(' ' || w.word || ' ' in t.words) > 0 order by char_length(w.word) desc limit 1;
$$;

-- The columns to look at are the arguments. A text that was there before is only looked at when it
-- changes. A line break inside JSON is written as \n and would stick to the next word.
create function social.guard_words() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  now_row jsonb := to_jsonb(new);
  old_row jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}' end;
  field text;
  word text;
begin
  foreach field in array tg_argv loop
    continue when now_row->field is not distinct from old_row->field;
    word := social.blocked_word(case when jsonb_typeof(now_row->field) = 'string' then now_row->>field
      else regexp_replace(now_row->>field, '\\+[nrtbf]', ' ', 'g') end);
    if word is not null then raise exception 'The word "%" is not allowed here. Change it and try again', word; end if;
  end loop;
  return new;
end $$;
create trigger social_words before insert or update of text, rich_delta on public.posts
  for each row execute function social.guard_words('text', 'rich_delta');
create trigger social_words before insert or update of text on public.post_comments
  for each row execute function social.guard_words('text');
create trigger social_words before insert or update of workout_title, snapshot on public.post_workout_shares
  for each row execute function social.guard_words('workout_title', 'snapshot');

create function social.guard_name() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  known public.profiles;
  word text;
begin
  -- The app saves with an upsert, which comes past here as an insert of a profile that exists.
  select * into known from public.profiles where user_id = new.user_id;
  if new.full_name is distinct from known.full_name then
    word := social.blocked_word(new.full_name);
    -- Without a signed-in user this is the sign-up itself: that goes on, without the name.
    if word is not null and auth.uid() is null then new.full_name := null; word := null; end if;
  end if;
  if word is null and new.handle is distinct from known.handle then
    word := social.blocked_word(new.handle);
    if word is not null and auth.uid() is null then new.handle := known.handle; word := null; end if;
  end if;
  if word is not null then raise exception 'The word "%" is not allowed in a name. Choose another one', word; end if;
  return new;
end $$;
-- Its name puts it before the trigger that makes up a handle when there is none.
create trigger a_social_name before insert or update of full_name, handle on public.profiles
  for each row execute function social.guard_name();

-- ===== Who may run what

revoke all on social.unused_photos, social.blocked_words from public, anon, authenticated;
revoke all on function social.report_retention(), social.unused_photo_wait(), social.without_health(jsonb), social.clean_share(), social.photo_lock(text),
  social.check_photo(), social.reason_text(text), social.tell_moderators(text), social.plain_words(text), social.blocked_word(text),
  social.guard_words(), social.guard_name() from public, anon, authenticated;
-- This one runs as the person who writes.
grant execute on function social.without_health(jsonb) to authenticated, service_role;
revoke all on function public.social_appeal(uuid, text), public.progressa_claim_unused_photos(integer), public.progressa_purge_reports() from public, anon, authenticated;
grant execute on function public.social_appeal(uuid, text) to authenticated;
grant execute on function public.progressa_claim_unused_photos(integer), public.progressa_purge_reports() to service_role;

reset role;
notify pgrst, 'reload schema';
commit;
