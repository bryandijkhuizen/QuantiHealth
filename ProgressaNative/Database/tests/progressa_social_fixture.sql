-- A copy of the social part of the Progressa database as it was in production on 2026-12-30, after
-- 20261231_progressa_profiles_private.sql, with stand-ins for what Supabase itself provides.
-- Definitions only. For a disposable test cluster; see "Social" in ../README.md.
-- Everything below "Production" is an export: do not tidy it, the test is that the migration can.
do $$ declare r text; begin
  foreach r in array array['anon', 'authenticated'] loop
    if not exists (select 1 from pg_roles where rolname = r) then execute format('create role %I nologin', r); end if;
  end loop;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname = 'postgres') then create role postgres nologin bypassrls createrole; end if;
end $$;
grant anon, authenticated, service_role to postgres;
grant all on schema public to postgres;
grant usage on schema public to anon, authenticated, service_role;

create schema auth; create schema storage; create schema supabase_functions; create schema net;
grant usage on schema auth to public;
grant usage on schema storage to public;
grant usage on schema supabase_functions, net to postgres;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.user_id', true), '')::uuid $$;
create table auth.users(id uuid primary key default gen_random_uuid());
grant all on auth.users to postgres;
create table storage.buckets(id text primary key, name text not null, public boolean default false, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id), name text not null, created_at timestamptz default now());
alter table storage.objects enable row level security;
grant all on storage.objects to anon, authenticated, service_role, postgres;
create function storage.foldername(name text) returns text[] language sql immutable as $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
insert into storage.buckets(id, name) values ('avatars', 'avatars');

-- Every message to the old project would be counted here.
create table net.calls(id bigserial primary key);
create function net.http_post(url text, body jsonb, headers jsonb) returns bigint language sql security definer as $$ insert into net.calls default values returning id $$;
create function supabase_functions.http_request() returns trigger language plpgsql security definer as $$ begin insert into net.calls default values; return new; end $$;

set role postgres;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
create table public.workouts(id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade, title text, source text, created_at timestamptz default now());
create table public.exercises(id uuid primary key default gen_random_uuid(), name text not null);
create table public.sets(id uuid primary key default gen_random_uuid(), workout_id uuid references public.workouts(id) on delete cascade, exercise_id uuid references public.exercises(id), exercise_block_id uuid, weight_kg numeric, reps integer, created_at timestamptz default now());
create table public.workout_health_metadata(workout_id uuid primary key references public.workouts(id) on delete cascade, activity_type text, duration_secs integer, calories numeric, avg_heart_rate numeric, max_heart_rate numeric, location text, distance_m numeric, route_points jsonb);
alter table public.workouts enable row level security;
create policy workouts_own on public.workouts for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create table public.admins(user_id uuid not null constraint admins_pkey primary key constraint admins_user_id_fkey references auth.users(id) on delete cascade, created_at timestamptz not null default now());
alter table public.admins enable row level security;
-- Two of the many other functions that everyone may run.
create function public.start_routine(uuid) returns uuid language sql security definer as $$ select $1 $$;
create function public.process_referrals() returns integer language sql security definer as $$ select 0 $$;

-- ===== Production
set check_function_bodies = off;
create type public.follow_status as enum ('requested', 'accepted');
create type public.measurement_kind as enum ('WEIGHT_KG', 'PERCENT', 'CIRCUMFERENCE_CM');
create type public.measurement_type as enum ('WEIGHT', 'BODY_FAT', 'CHEST', 'WAIST', 'LEFT_ARM', 'RIGHT_ARM', 'HIPS', 'LEFT_THIGH', 'RIGHT_THIGH', 'NECK');
create type public.supplement_frequency as enum ('daily', 'weekly', 'custom');
create type public.supplement_reminder_frequency as enum ('daily', 'weekly');
create type public.unit_system as enum ('metric', 'imperial');
CREATE TABLE public.notification_prefs (
    user_id uuid NOT NULL,
    plateau_enabled boolean DEFAULT false NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    plateau_weeks integer DEFAULT 4 NOT NULL,
    push_new_followers boolean DEFAULT true NOT NULL,
    push_likes boolean DEFAULT true NOT NULL,
    push_comments boolean DEFAULT true NOT NULL,
    CONSTRAINT notification_prefs_plateau_weeks_check CHECK ((plateau_weeks = ANY (ARRAY[2, 3, 4, 6, 8])))
);
CREATE TABLE public.notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    actor_id uuid,
    type text NOT NULL,
    post_id uuid,
    comment_id uuid,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    read_at timestamp with time zone,
    handled_at timestamp with time zone,
    handled_action text,
    CONSTRAINT notifications_handled_action_check CHECK (((handled_action IS NULL) OR (handled_action = ANY (ARRAY['accepted'::text, 'declined'::text]))))
);
CREATE TABLE public.post_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    post_id uuid NOT NULL,
    user_id uuid NOT NULL,
    text text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    edited_at timestamp with time zone,
    parent_comment_id uuid,
    reply_to_comment_id uuid,
    CONSTRAINT post_comments_text_check CHECK (((char_length(text) >= 1) AND (char_length(text) <= 1000)))
);
ALTER TABLE ONLY public.post_comments REPLICA IDENTITY FULL;
CREATE VIEW public.post_comment_counts AS
 SELECT post_comments.post_id,
    (count(*))::integer AS comments_count
   FROM public.post_comments
  GROUP BY post_comments.post_id;
CREATE TABLE public.post_comment_likes (
    comment_id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE ONLY public.post_comment_likes REPLICA IDENTITY FULL;
CREATE TABLE public.post_likes (
    post_id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE ONLY public.post_likes REPLICA IDENTITY FULL;
CREATE TABLE public.post_workout_shares (
    post_id uuid NOT NULL,
    workout_id uuid NOT NULL,
    workout_title text NOT NULL,
    snapshot jsonb NOT NULL
);
CREATE TABLE public.posts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    author_id uuid NOT NULL,
    type text NOT NULL,
    text text,
    visibility text DEFAULT 'public'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    rich_delta jsonb
);
CREATE TABLE public.profile_follows (
    follower_id uuid NOT NULL,
    following_id uuid NOT NULL,
    status public.follow_status DEFAULT 'requested'::public.follow_status NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    accepted_at timestamp with time zone,
    CONSTRAINT profile_follows_no_self CHECK ((follower_id <> following_id))
);
CREATE TABLE public.profiles (
    user_id uuid NOT NULL,
    full_name text,
    height_cm numeric,
    birthdate date,
    country text,
    sex text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    unit_system public.unit_system DEFAULT 'metric'::public.unit_system NOT NULL,
    stripe_customer_id text,
    avatar_path text,
    profile_visibility text DEFAULT 'public'::text NOT NULL,
    handle text,
    handle_updated_at timestamp with time zone DEFAULT now(),
    timezone text,
    discovery_visibility text DEFAULT 'public'::text NOT NULL,
    can_write_food_dataset boolean DEFAULT false NOT NULL,
    CONSTRAINT profiles_discovery_visibility_check CHECK ((discovery_visibility = ANY (ARRAY['public'::text, 'private'::text]))),
    CONSTRAINT profiles_handle_format CHECK (((handle IS NULL) OR (handle ~ '^[a-z0-9][a-z0-9_]{2,19}$'::text))),
    CONSTRAINT profiles_profile_visibility_check CHECK ((profile_visibility = ANY (ARRAY['public'::text, 'private'::text])))
);
CREATE VIEW public.public_profiles AS
 SELECT profiles.user_id,
    COALESCE(NULLIF(TRIM(BOTH FROM profiles.full_name), ''::text), 'User'::text) AS full_name,
    NULLIF(TRIM(BOTH FROM profiles.avatar_path), ''::text) AS avatar_path,
    profiles.handle
   FROM public.profiles;
CREATE TABLE public.push_devices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    fcm_token text NOT NULL,
    platform text,
    created_at timestamp with time zone DEFAULT now(),
    last_seen_at timestamp with time zone DEFAULT now(),
    CONSTRAINT push_devices_platform_check CHECK ((platform = ANY (ARRAY['ios'::text, 'android'::text])))
);
CREATE TABLE public.push_tokens (
    user_id uuid NOT NULL,
    token text NOT NULL,
    platform text DEFAULT 'ios'::text NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE ONLY public.notification_prefs
    ADD CONSTRAINT notification_prefs_pkey PRIMARY KEY (user_id);
ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.post_comment_likes
    ADD CONSTRAINT post_comment_likes_pkey PRIMARY KEY (comment_id, user_id);
ALTER TABLE ONLY public.post_comments
    ADD CONSTRAINT post_comments_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.post_likes
    ADD CONSTRAINT post_likes_pkey PRIMARY KEY (post_id, user_id);
ALTER TABLE ONLY public.post_workout_shares
    ADD CONSTRAINT post_workout_shares_pkey PRIMARY KEY (post_id);
ALTER TABLE ONLY public.posts
    ADD CONSTRAINT posts_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.profile_follows
    ADD CONSTRAINT profile_follows_pkey PRIMARY KEY (follower_id, following_id);
ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (user_id);
ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_user_id_key UNIQUE (user_id);
ALTER TABLE ONLY public.push_devices
    ADD CONSTRAINT push_devices_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.push_devices
    ADD CONSTRAINT push_devices_user_id_fcm_token_key UNIQUE (user_id, fcm_token);
ALTER TABLE ONLY public.push_devices
    ADD CONSTRAINT push_devices_user_platform_uniq UNIQUE (user_id, platform);
ALTER TABLE ONLY public.push_tokens
    ADD CONSTRAINT push_tokens_pkey PRIMARY KEY (user_id, token);
CREATE INDEX idx_notifications_user_id ON public.notifications USING btree (user_id);
CREATE INDEX idx_notifications_user_type_created ON public.notifications USING btree (user_id, type, created_at DESC);
CREATE INDEX idx_notifications_user_unhandled ON public.notifications USING btree (user_id) WHERE (handled_at IS NULL);
CREATE INDEX idx_notifications_user_unread ON public.notifications USING btree (user_id) WHERE (read_at IS NULL);
CREATE INDEX notifications_user_created_idx ON public.notifications USING btree (user_id, created_at DESC);
CREATE INDEX notifications_user_read_idx ON public.notifications USING btree (user_id, read_at);
CREATE INDEX post_comment_likes_comment_id_idx ON public.post_comment_likes USING btree (comment_id);
CREATE INDEX post_comment_likes_user_id_idx ON public.post_comment_likes USING btree (user_id);
CREATE INDEX post_comments_parent_created_at_idx ON public.post_comments USING btree (parent_comment_id, created_at);
CREATE INDEX post_comments_post_id_created_at_idx ON public.post_comments USING btree (post_id, created_at DESC);
CREATE INDEX post_comments_post_id_parent_created_at_idx ON public.post_comments USING btree (post_id, parent_comment_id, created_at);
CREATE INDEX post_comments_post_parent_created_idx ON public.post_comments USING btree (post_id, parent_comment_id, created_at);
CREATE INDEX post_comments_reply_to_idx ON public.post_comments USING btree (reply_to_comment_id);
CREATE INDEX post_comments_user_id_created_at_idx ON public.post_comments USING btree (user_id, created_at DESC);
CREATE INDEX post_likes_post_created_idx ON public.post_likes USING btree (post_id, created_at DESC);
CREATE INDEX post_likes_user_created_idx ON public.post_likes USING btree (user_id, created_at DESC);
CREATE INDEX post_workout_shares_workout_idx ON public.post_workout_shares USING btree (workout_id);
CREATE INDEX posts_author_created_idx ON public.posts USING btree (author_id, created_at DESC);
CREATE INDEX posts_type_idx ON public.posts USING btree (type);
CREATE INDEX posts_visibility_idx ON public.posts USING btree (visibility);
CREATE INDEX profile_follows_follower_idx ON public.profile_follows USING btree (follower_id, status);
CREATE INDEX profile_follows_following_idx ON public.profile_follows USING btree (following_id, status);
CREATE UNIQUE INDEX profiles_handle_unique_ci ON public.profiles USING btree (lower(handle)) WHERE (handle IS NOT NULL);
CREATE INDEX profiles_stripe_customer_idx ON public.profiles USING btree (stripe_customer_id);
CREATE INDEX profiles_user_unit_system_idx ON public.profiles USING btree (user_id, unit_system);
CREATE UNIQUE INDEX push_devices_fcm_token_uniq ON public.push_devices USING btree (fcm_token);
CREATE INDEX push_devices_last_seen_idx ON public.push_devices USING btree (last_seen_at DESC);
CREATE INDEX push_devices_user_id_idx ON public.push_devices USING btree (user_id);
CREATE UNIQUE INDEX push_devices_user_token_unique ON public.push_devices USING btree (user_id, fcm_token);
CREATE UNIQUE INDEX push_devices_user_token_uq ON public.push_devices USING btree (user_id, fcm_token);
CREATE INDEX push_tokens_user_idx ON public.push_tokens USING btree (user_id);
CREATE OR REPLACE FUNCTION public.block_follow_if_undiscoverable()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  dv text;
begin
  select discovery_visibility
    into dv
  from public.profiles
  where user_id = new.following_id;
  if dv is null then
    raise exception 'Target profile not found';
  end if;
  if lower(dv) = 'private' then
    raise exception 'This user cannot be followed';
  end if;
  return new;
end
$function$
;
CREATE OR REPLACE FUNCTION public.can_view_profile(p_target uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    case
      when auth.uid() is null then false
      when auth.uid() = p_target then true
      when exists (
        select 1
        from public.profiles p
        where p.user_id = p_target
          and lower(coalesce(p.profile_visibility, 'public')) = 'public'
      ) then true
      when exists (
        select 1
        from public.profile_follows f
        where f.follower_id = auth.uid()
          and f.following_id = p_target
          and f.status = 'accepted'
      ) then true
      else false
    end
$function$
;
CREATE OR REPLACE FUNCTION public.can_view_profile(p_viewer uuid, p_target uuid)
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
AS $function$
  select
    case
      when p_target is null then false
      when p_viewer is not null and p_viewer = p_target then true
      when coalesce(p.profile_visibility, 'public') = 'public' then true
      else false
    end
  from public.profiles p
  where p.user_id = p_target;
$function$
;
CREATE OR REPLACE FUNCTION public.create_notification(p_user_id uuid, p_actor_id uuid, p_type text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.notifications (user_id, actor_id, type, payload)
  values (p_user_id, p_actor_id, p_type, coalesce(p_payload, '{}'::jsonb));
end
$function$
;
CREATE OR REPLACE FUNCTION public.create_workout_share_post(p_workout_id uuid, p_text text DEFAULT NULL::text, p_visibility text DEFAULT 'public'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_me uuid := auth.uid();
  v_owner uuid;
  v_title text;
  v_snapshot jsonb;
  v_post_id uuid;
begin
  if v_me is null then
    raise exception 'Not logged in';
  end if;
  if p_visibility not in ('public','friends','private') then
    raise exception 'Invalid visibility';
  end if;
  -- ownership + title
  select w.user_id, coalesce(nullif(trim(w.title),''), 'Workout')
    into v_owner, v_title
  from public.workouts w
  where w.id = p_workout_id;
  if v_owner is null then
    raise exception 'Workout not found';
  end if;
  if v_owner <> v_me then
    raise exception 'Not your workout';
  end if;
  -- build snapshot: [{exercise_name, exercise_block_id, sets:[{weight_kg,reps,created_at}]}]
  select coalesce(jsonb_agg(g order by (g->>'first_created_at')::timestamptz asc), '[]'::jsonb)
    into v_snapshot
  from (
    select jsonb_build_object(
      'exercise_name', ex.name,
      'exercise_block_id', s.exercise_block_id,
      'first_created_at', min(s.created_at),
      'sets', jsonb_agg(
        jsonb_build_object(
          'weight_kg', s.weight_kg,
          'reps', s.reps,
          'created_at', s.created_at
        )
        order by s.created_at asc
      )
    ) as g
    from public.sets s
    join public.exercises ex on ex.id = s.exercise_id
    where s.workout_id = p_workout_id
    group by ex.name, s.exercise_block_id
  ) t;
  insert into public.posts (author_id, type, text, visibility)
  values (v_me, 'workout_share', nullif(trim(p_text),''), p_visibility)
  returning id into v_post_id;
  insert into public.post_workout_shares (post_id, workout_id, workout_title, snapshot)
  values (v_post_id, p_workout_id, v_title, v_snapshot);
  return v_post_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.create_workout_share_post(p_workout_id uuid, p_workout_title text, p_snapshot jsonb, p_text text DEFAULT NULL::text, p_visibility text DEFAULT 'public'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_post_id uuid;
  v_author_id uuid;
begin
  v_author_id := auth.uid();
  if v_author_id is null then
    raise exception 'Not logged in';
  end if;
  insert into posts (author_id, type, text, visibility)
  values (
    v_author_id,
    'workout_share',
    nullif(trim(p_text), ''),
    case when p_visibility in ('public','friends','private') then p_visibility else 'public' end
  )
  returning id into v_post_id;
  insert into post_workout_shares (post_id, workout_id, workout_title, snapshot)
  values (
    v_post_id,
    p_workout_id,
    coalesce(nullif(trim(p_workout_title), ''), 'Workout'),
    p_snapshot
  );
  return v_post_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.ensure_profile_handle()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  candidate text;
  tries int := 0;
begin
  -- normalize when provided
  if new.handle is not null then
    new.handle := lower(btrim(new.handle));
  end if;
  -- INSERT: if handle missing -> generate random UNIQUE handle
  if (tg_op = 'INSERT') then
    if new.handle is null or new.handle = '' then
      loop
        tries := tries + 1;
        candidate := substring(md5(random()::text) from 1 for 12); -- 12 chars
        -- ensure starts with [a-z0-9] and matches your check
        candidate := regexp_replace(candidate, '[^a-z0-9]', 'a', 'g');
        exit when not exists (select 1 from public.profiles p where p.handle = candidate);
        if tries > 30 then
          raise exception 'Could not generate unique handle';
        end if;
      end loop;
      new.handle := candidate;
      -- ✅ IMPORTANT: auto-generated handle should NOT start cooldown
      new.handle_updated_at := null;
    else
      -- user provided on insert -> count as "set now"
      new.handle_updated_at := now();
    end if;
    return new;
  end if;
  -- UPDATE: only enforce cooldown if handle ACTUALLY changes
  if (tg_op = 'UPDATE') then
    -- if handle not changed (including casing/spaces) -> do nothing
    if lower(coalesce(old.handle, '')) = lower(coalesce(new.handle, '')) then
      new.handle := old.handle; -- keep exactly as stored
      new.handle_updated_at := old.handle_updated_at;
      return new;
    end if;
    -- real change -> cooldown check
    if old.handle_updated_at is not null and now() < old.handle_updated_at + interval '14 days' then
      raise exception 'HANDLE_COOLDOWN_14D';
    end if;
    new.handle_updated_at := now();
    return new;
  end if;
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.feed_posts(p_limit integer DEFAULT 30, p_before timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, author_name text, author_handle text, author_avatar_path text, workout_id uuid, workout_title text, snapshot jsonb, like_count integer, viewer_has_liked boolean, comments_count integer)
 LANGUAGE sql
 STABLE
AS $function$
  select
    p.id,
    p.author_id,
    p.type,
    p.text,
    p.rich_delta,
    p.visibility,
    p.created_at,
    pr.full_name as author_name,
    pr.handle as author_handle,
    pr.avatar_path as author_avatar_path,
    pws.workout_id,
    pws.workout_title,
    pws.snapshot,
    (select count(*)::int
     from public.post_likes pl
     where pl.post_id = p.id
    ) as like_count,
    exists (
      select 1
      from public.post_likes pl2
      where pl2.post_id = p.id
        and pl2.user_id = auth.uid()
    ) as viewer_has_liked,
    (select count(*)::int
     from public.post_comments pc
     where pc.post_id = p.id
    ) as comments_count
  from public.posts p
  left join public.post_workout_shares pws
    on pws.post_id = p.id
  left join public.public_profiles pr
    on pr.user_id = p.author_id
  where
    p.visibility = 'public'
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit p_limit;
$function$
;
CREATE OR REPLACE FUNCTION public.fn_delete_follow_notifications()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- Remove the follow_request notification that the followed user received.
  delete from public.notifications
  where type      = 'follow_request'
    and actor_id  = OLD.follower_id
    and user_id   = OLD.following_id;
  -- Remove the follow_accepted notification that the follower received.
  delete from public.notifications
  where type      = 'follow_accepted'
    and actor_id  = OLD.following_id
    and user_id   = OLD.follower_id;
  return OLD;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.fn_delete_health_import_notification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if OLD.source = 'health_import' then
    delete from public.notifications
    where type    = 'health_import'
      and (payload->>'workout_id')::uuid = OLD.id;
  end if;
  return OLD;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.fn_delete_like_notification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  delete from public.notifications
  where type      = 'post_like'
    and actor_id  = OLD.user_id
    and post_id   = OLD.post_id;
  return OLD;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.follow_stats(p_uid uuid)
 RETURNS TABLE(followers_count bigint, following_count bigint, can_open_lists boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me uuid;
  ok boolean;
begin
  me := auth.uid();
  if me is null then
    raise exception 'Not logged in';
  end if;
  ok := public.can_view_profile(p_uid);
  -- counts: we count only ACCEPTED and only for discoverable profiles on the other side
  return query
  select
    (
      select count(*)
      from public.profile_follows f
      join public.profiles p on p.user_id = f.follower_id
      where f.following_id = p_uid
        and f.status = 'accepted'
        and lower(coalesce(p.discovery_visibility,'public')) = 'public'
    ) as followers_count,
    (
      select count(*)
      from public.profile_follows f
      join public.profiles p on p.user_id = f.following_id
      where f.follower_id = p_uid
        and f.status = 'accepted'
        and lower(coalesce(p.discovery_visibility,'public')) = 'public'
    ) as following_count,
    ok as can_open_lists;
end
$function$
;
CREATE OR REPLACE FUNCTION public.generate_unique_handle()
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare
  h text;
begin
  loop
    -- 8 chars base36-ish, met prefix
    h := 'p' || lower(substr(md5(gen_random_uuid()::text), 1, 10)); -- bv p3fa9c1d2e0
    exit when not exists (select 1 from public.profiles where handle = h);
  end loop;
  return h;
end $function$
;
CREATE OR REPLACE FUNCTION public.get_follow_status(p_target uuid)
 RETURNS TABLE(status text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(
    (
      select f.status::text
      from public.profile_follows f
      where f.follower_id = auth.uid()
        and f.following_id = p_target
      limit 1
    ),
    'none'
  );
$function$
;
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
      -- Health-import fields (null for regular workouts, present for health imports)
      'activity_type',  hm.activity_type,
      'activityType',   hm.activity_type,
      'duration_secs',  hm.duration_secs,
      'calories',       hm.calories,
      'avg_heart_rate', hm.avg_heart_rate,
      'max_heart_rate', hm.max_heart_rate,
      'location',       hm.location,
      'distance_m',     hm.distance_m,
      'distanceM',      hm.distance_m,
      'route_points',   hm.route_points,
      'routePoints',    hm.route_points
    ) AS live_data
  FROM posts p
  JOIN post_workout_shares pws ON pws.post_id = p.id
  JOIN workouts w ON w.id = pws.workout_id::uuid
  LEFT JOIN workout_health_metadata hm ON hm.workout_id = w.id
  WHERE p.id = ANY(p_post_ids)
    AND (p.visibility = 'public' OR p.author_id = v_me);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.get_profile_card(target_user uuid)
 RETURNS TABLE(user_id uuid, full_name text, avatar_path text, profile_visibility text, is_following boolean, is_followed_by boolean, is_friend boolean, is_locked boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  viewer uuid := auth.uid();
  vis text;
  nm text;
  av text;
  following boolean := false;
  followed_by boolean := false;
  friend boolean := false;
begin
  -- target exists?
  select
    p.profile_visibility,
    coalesce(nullif(trim(p.full_name), ''), 'User'),
    nullif(trim(p.avatar_path), '')
  into vis, nm, av
  from profiles p
  where p.user_id = target_user;
  if vis is null then
    return;
  end if;
  -- if not logged in -> treat as locked unless public
  if viewer is null then
    following := false;
    followed_by := false;
    friend := false;
    return query
    select
      target_user,
      nm,
      av,
      vis,
      following,
      followed_by,
      friend,
      (vis <> 'public') as is_locked;
    return;
  end if;
  -- relations
  select exists(
    select 1 from follows f
    where f.follower_id = viewer and f.following_id = target_user
  ) into following;
  select exists(
    select 1 from follows f
    where f.follower_id = target_user and f.following_id = viewer
  ) into followed_by;
  friend := following and followed_by;
  return query
  select
    target_user,
    nm,
    av,
    vis,
    following,
    followed_by,
    friend,
    case
      when viewer = target_user then false
      when vis = 'public' then false
      when vis = 'friends' then not friend
      when vis = 'private' then true
      else true
    end as is_locked;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.get_profile_view(target_user uuid)
 RETURNS TABLE(user_id uuid, full_name text, avatar_path text, profile_visibility text, is_following boolean, is_followed_by boolean, is_friend boolean, is_locked boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  viewer uuid := auth.uid();
  vis text;
  nm text;
  av text;
begin
  -- target exists?
  select
    p.profile_visibility,
    coalesce(nullif(trim(p.full_name), ''), 'User'),
    nullif(trim(p.avatar_path), '')
  into vis, nm, av
  from public.profiles p
  where p.user_id = target_user;
  if vis is null then
    return;
  end if;
  -- no follow system anymore
  return query
  select
    target_user as user_id,
    nm as full_name,
    av as avatar_path,
    vis as profile_visibility,
    false as is_following,
    false as is_followed_by,
    false as is_friend,
    case
      when viewer is null then (vis <> 'public')          -- logged out => only public is open
      when viewer = target_user then false               -- your own profile is always open
      when vis = 'public' then false
      when vis = 'private' then true
      when vis = 'friends' then true                     -- friends-mode can't be satisfied anymore
      else true
    end as is_locked;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.profiles (
    user_id,
    created_at,
    updated_at
  )
  values (
    new.id,
    now(),
    now()
  )
  on conflict (user_id) do nothing;
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.handle_new_user_create_profile_and_sub()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  insert into public.profiles (user_id, tier)
  values (new.id, 'free')
  on conflict (user_id) do nothing;
  insert into public.subscriptions (
    user_id, tier, status, provider, billing_period,
    current_period_start, current_period_end
  )
  values (
    new.id, 'free', 'active', 'manual', 'monthly',
    now(), (now() + interval '100 years')
  )
  on conflict (user_id) do nothing;
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.list_feed_posts(p_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_lim integer DEFAULT 30)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, author_name text, author_handle text, author_avatar_path text, workout_id uuid, workout_title text, snapshot text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with me as (
    select auth.uid() as uid
  ),
  following as (
    select pf.following_id as uid
    from public.profile_follows pf
    join me on true
    where pf.follower_id = me.uid
      and pf.status = 'accepted'
  ),
  scope as (
    -- ✅ include myself ALWAYS
    select uid from me
    union
    select uid from following
  )
  select
    p.id,
    p.author_id,
    p.type,
    p.text,
    p.rich_delta,
    p.visibility,
    p.created_at,
    pr.full_name as author_name,
    pr.handle as author_handle,
    pr.avatar_path as author_avatar_path,
    ws.workout_id,
    ws.workout_title,
    ws.snapshot
  from public.posts p
  join scope s on s.uid = p.author_id
  left join public.profiles pr on pr.user_id = p.author_id
  left join public.post_workout_shares ws on ws.post_id = p.id
  where
    -- ✅ VISIBILITY RULES (v1: simple & safe)
    -- - always show my own posts
    -- - show public posts from others
    (
      p.author_id = auth.uid()
      or coalesce(p.visibility, 'public') = 'public'
    )
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit greatest(1, least(p_lim, 100));
$function$
;
CREATE OR REPLACE FUNCTION public.list_feed_posts_following(p_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_lim integer DEFAULT 25)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, author_name text, author_handle text, author_avatar_path text, like_count integer, viewer_has_liked boolean, comments_count integer, workout_id uuid, workout_title text, workout_snapshot jsonb)
 LANGUAGE sql
 STABLE
AS $function$
  with me as (
    select auth.uid() as uid
  ),
  followed as (
    select pf.following_id as uid
    from public.profile_follows pf
    join me on me.uid = pf.follower_id
    where pf.status = 'accepted'
  ),
  base as (
    select
      p.id,
      p.author_id,
      p.type,
      p.text,
      p.rich_delta,
      p.visibility,
      p.created_at,
      pr.full_name as author_name,
      pr.handle as author_handle,
      pr.avatar_path as author_avatar_path,
      pws.workout_id,
      pws.workout_title,
      -- ✅ Normalize snapshot:
      -- if snapshot is a JSONB string (because you inserted jsonEncode),
      -- unwrap it (text) and cast to jsonb object.
      case
        when pws.snapshot is null then null
        when jsonb_typeof(pws.snapshot) = 'string' then
          nullif(pws.snapshot #>> '{}', '')::jsonb
        else
          pws.snapshot
      end as snap_obj
    from public.posts p
    join public.public_profiles pr on pr.user_id = p.author_id
    left join public.post_workout_shares pws on pws.post_id = p.id
    join me on true
    where
      (p.author_id = me.uid or p.author_id in (select uid from followed))
      and (p_before is null or p.created_at < p_before)
      and p.visibility in ('public','friends','private')
  ),
  enriched as (
    select
      b.*,
      -- ✅ workout performed_at: earliest set timestamp inside snapshot
      -- (fallback to post.created_at if missing)
      (
        select min((s->>'created_at')::timestamptz)
        from jsonb_array_elements(coalesce(b.snap_obj->'groups','[]'::jsonb)) g
        cross join lateral jsonb_array_elements(coalesce(g->'sets','[]'::jsonb)) s
        where (s ? 'created_at') and (s->>'created_at') is not null and (s->>'created_at') <> ''
      ) as workout_performed_at
    from base b
  )
  select
    e.id,
    e.author_id,
    e.type,
    e.text,
    e.rich_delta,
    e.visibility,
    e.created_at,
    coalesce(nullif(e.author_name, ''), 'User') as author_name,
    nullif(e.author_handle, '') as author_handle,
    nullif(e.author_avatar_path, '') as author_avatar_path,
    -- likes
    coalesce((
      select count(*)::int
      from public.post_likes pl
      where pl.post_id = e.id
    ), 0) as like_count,
    coalesce((
      select exists(
        select 1
        from public.post_likes pl2
        join me on me.uid = pl2.user_id
        where pl2.post_id = e.id
      )
    ), false) as viewer_has_liked,
    -- comments
    coalesce((
      select count(*)::int
      from public.post_comments pc
      where pc.post_id = e.id
    ), 0) as comments_count,
    e.workout_id,
    e.workout_title,
    e.snap_obj as workout_snapshot
  from enriched e
  order by
    -- ✅ sort logic:
    -- workout_share -> use workout_performed_at
    -- otherwise -> use post.created_at
    coalesce(
      case when e.type = 'workout_share' then e.workout_performed_at end,
      e.created_at
    ) desc
  limit p_lim;
$function$
;
CREATE OR REPLACE FUNCTION public.list_feed_posts_popular(p_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_lim integer DEFAULT 30, p_since_days integer DEFAULT 7)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, author_name text, author_handle text, author_avatar_path text, workout_snapshot text, workout_id uuid, workout_title text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with base as (
    select
      p.*,
      coalesce(lc.like_count, 0) as like_count
    from posts p
    left join (
      select post_id, count(*)::int as like_count
      from post_likes
      group by post_id
    ) lc on lc.post_id = p.id
    where
      (p_before is null or p.created_at < p_before)
      and p.created_at >= (now() - make_interval(days => p_since_days))
      and (
        p.visibility = 'public'
        or p.author_id = auth.uid()
      )
  )
  select
    b.id,
    b.author_id,
    b.type,
    b.text,
    b.rich_delta,
    b.visibility,
    b.created_at,
    pr.full_name as author_name,
    pr.handle as author_handle,
    pr.avatar_path as author_avatar_path,
    ws.snapshot as workout_snapshot,
    ws.workout_id,
    ws.workout_title
  from base b
  join profiles pr on pr.user_id = b.author_id
  left join post_workout_shares ws on ws.post_id = b.id
  order by
    b.like_count desc,
    b.created_at desc
  limit p_lim;
$function$
;
CREATE OR REPLACE FUNCTION public.list_feed_posts_recent(p_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_lim integer DEFAULT 30)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, author_name text, author_handle text, author_avatar_path text, workout_snapshot text, workout_id uuid, workout_title text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    p.id,
    p.author_id,
    p.type,
    p.text,
    p.rich_delta,
    p.visibility,
    p.created_at,
    pr.full_name as author_name,
    pr.handle as author_handle,
    pr.avatar_path as author_avatar_path,
    ws.snapshot as workout_snapshot,
    ws.workout_id,
    ws.workout_title
  from posts p
  join profiles pr on pr.user_id = p.author_id
  left join post_workout_shares ws on ws.post_id = p.id
  where
    (p_before is null or p.created_at < p_before)
    and (
      p.visibility = 'public'
      or p.author_id = auth.uid()
    )
  order by p.created_at desc
  limit p_lim;
$function$
;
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
    p.country,
    p.avatar_path,
    p.profile_visibility,
    p.discovery_visibility
  from public.profile_follows f
  join public.profiles p on p.user_id = f.follower_id
  where f.following_id = uid
    and f.status = 'accepted'
    and lower(coalesce(p.discovery_visibility,'public')) = 'public'
  order by p.created_at desc
  limit greatest(coalesce(lim, 200), 1)
  offset greatest(coalesce(off, 0), 0);
end
$function$
;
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
    p.country,
    p.avatar_path,
    p.profile_visibility,
    p.discovery_visibility
  from public.profile_follows f
  join public.profiles p on p.user_id = f.following_id
  where f.follower_id = uid
    and f.status = 'accepted'
    and lower(coalesce(p.discovery_visibility,'public')) = 'public'
  order by p.created_at desc
  limit greatest(coalesce(lim, 200), 1)
  offset greatest(coalesce(off, 0), 0);
end
$function$
;
CREATE OR REPLACE FUNCTION public.list_following_feed_posts(p_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_lim integer DEFAULT 20)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, author_full_name text, author_handle text, author_avatar_path text, workout_id uuid, workout_title text, snapshot jsonb)
 LANGUAGE sql
 SECURITY DEFINER
AS $function$
  select
    p.id,
    p.author_id,
    p.type,
    p.text,
    p.rich_delta,
    p.visibility,
    p.created_at,
    pr.full_name as author_full_name,
    pr.handle as author_handle,
    pr.avatar_path as author_avatar_path,
    ws.workout_id,
    ws.workout_title,
    ws.snapshot
  from posts p
  join profiles pr
    on pr.user_id = p.author_id
  left join post_workout_shares ws
    on ws.post_id = p.id
  where
    (
      -- my own posts
      p.author_id = auth.uid()
      -- OR posts from people I follow (accepted only)
      or exists (
        select 1
        from profile_follows f
        where
          f.follower_id = auth.uid()
          and f.following_id = p.author_id
          and f.status = 'accepted'
      )
    )
    and p.visibility != 'private'
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit p_lim;
$function$
;
CREATE OR REPLACE FUNCTION public.list_notifications_inbox(lim integer DEFAULT 80)
 RETURNS TABLE(id uuid, user_id uuid, actor_id uuid, type text, post_id uuid, comment_id uuid, payload jsonb, created_at timestamp with time zone, read_at timestamp with time zone, handled_at timestamp with time zone, handled_action text, actor_full_name text, actor_handle text, actor_avatar_path text, actor_profile_visibility text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    n.id,
    n.user_id,
    n.actor_id,
    n.type,
    n.post_id,
    n.comment_id,
    n.payload,
    n.created_at,
    n.read_at,
    n.handled_at,
    n.handled_action,
    coalesce(p.full_name, 'User') as actor_full_name,
    p.handle as actor_handle,
    p.avatar_path as actor_avatar_path,
    coalesce(p.profile_visibility, 'public') as actor_profile_visibility
  from public.notifications n
  left join public.profiles p on p.user_id = n.actor_id
  where n.user_id = auth.uid()
  order by n.created_at desc
  limit lim;
$function$
;
CREATE OR REPLACE FUNCTION public.list_post_likers(p_post_id uuid, p_lim integer DEFAULT 50)
 RETURNS TABLE(user_id uuid, full_name text, handle text, avatar_path text, created_at timestamp with time zone)
 LANGUAGE sql
 SECURITY DEFINER
AS $function$
  select
    l.user_id,
    p.full_name,
    p.handle,
    p.avatar_path,
    l.created_at
  from public.post_likes l
  join public.profiles p on p.user_id = l.user_id
  where l.post_id = p_post_id
  order by l.created_at desc
  limit p_lim;
$function$
;
CREATE OR REPLACE FUNCTION public.list_posts_for_profile(p_uid uuid, p_lim integer DEFAULT 30)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, workout_id uuid, workout_title text, snapshot jsonb, like_count integer, viewer_has_liked boolean, comments_count integer)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select
    p.id,
    p.author_id,
    p.type,
    p.text,
    p.rich_delta,
    p.visibility,
    p.created_at,
    w.workout_id,
    w.workout_title,
    w.snapshot,
    coalesce((
      select count(*)::int
      from public.post_likes pl
      where pl.post_id = p.id
    ), 0) as like_count,
    coalesce((
      select true
      from public.post_likes pl2
      where pl2.post_id = p.id
        and pl2.user_id = auth.uid()
      limit 1
    ), false) as viewer_has_liked,
    coalesce((
      select count(*)::int
      from public.post_comments pc
      where pc.post_id = p.id
    ), 0) as comments_count
  from public.posts p
  left join public.post_workout_shares w
    on w.post_id = p.id
  where p.author_id = p_uid
  order by p.created_at desc
  limit greatest(coalesce(p_lim, 30), 1);
$function$
;
CREATE OR REPLACE FUNCTION public.list_posts_for_public_profile(p_profile_uid uuid, p_lim integer)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, workout_id uuid, workout_title text, snapshot text, like_count integer, viewer_has_liked boolean, comments_count integer)
 LANGUAGE sql
 SECURITY DEFINER
AS $function$
  select
    p.id,
    p.author_id,
    p.type,
    p.text,
    p.rich_delta,
    p.visibility,
    p.created_at,
    w.workout_id,
    w.workout_title,
    w.snapshot,
    coalesce((
      select count(*)::int
      from public.post_likes pl
      where pl.post_id = p.id
    ), 0) as like_count,
    coalesce((
      select true
      from public.post_likes pl2
      where pl2.post_id = p.id
        and pl2.user_id = auth.uid()
      limit 1
    ), false) as viewer_has_liked,
    coalesce((
      select count(*)::int
      from public.post_comments pc
      where pc.post_id = p.id
    ), 0) as comments_count
  from public.posts p
  left join public.post_workout_shares w
    on w.post_id = p.id
  where p.author_id = p_profile_uid
  order by p.created_at desc
  limit p_lim;
$function$
;
CREATE OR REPLACE FUNCTION public.notify_post_comment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_post_owner uuid;
  v_parent_owner uuid;
  v_text_preview text;
  v_parent_text_preview text;
begin
  -- preview (kort houden)
  v_text_preview := left(coalesce(new.text, ''), 120);
  -- 1) Notify post owner (comment on your post)
  select p.author_id
    into v_post_owner
  from public.posts p
  where p.id = new.post_id;
  if v_post_owner is not null
     and v_post_owner <> new.user_id then
    insert into public.notifications
      (user_id, actor_id, type, post_id, comment_id, payload)
    values
      (v_post_owner, new.user_id, 'post_comment', new.post_id, new.id,
       jsonb_build_object(
         'text_preview', v_text_preview
       ));
  end if;
  -- 2) Notify parent comment owner (reply)
  if new.parent_comment_id is not null then
    select c.user_id, left(coalesce(c.text, ''), 120)
      into v_parent_owner, v_parent_text_preview
    from public.post_comments c
    where c.id = new.parent_comment_id;
    if v_parent_owner is not null
       and v_parent_owner <> new.user_id then
      insert into public.notifications
        (user_id, actor_id, type, post_id, comment_id, payload)
      values
        (v_parent_owner, new.user_id, 'comment_reply', new.post_id, new.id,
         jsonb_build_object(
           'text_preview', v_text_preview,
           'parent_comment_id', new.parent_comment_id,
           'parent_text_preview', v_parent_text_preview
         ));
    end if;
  end if;
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.notify_post_like()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_author uuid;
begin
  -- post author
  select p.author_id into v_author
  from public.posts p
  where p.id = new.post_id;
  if v_author is null then
    return new;
  end if;
  -- don't notify yourself
  if v_author = new.user_id then
    return new;
  end if;
  insert into public.notifications (user_id, actor_id, type, post_id, payload)
  values (
    v_author,
    new.user_id,
    'post_like',
    new.post_id,
    jsonb_build_object('message', 'Someone liked your post')
  );
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.profiles_by_ids(p_ids text[])
 RETURNS TABLE(user_id uuid, full_name text, country text, profile_visibility text, avatar_path text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    p.user_id,
    coalesce(p.full_name,'') as full_name,
    p.country,
    coalesce(p.profile_visibility,'public') as profile_visibility,
    p.avatar_path
  from public.profiles p
  where p.user_id::text = any(p_ids);
$function$
;
CREATE OR REPLACE FUNCTION public.request_follow(p_target uuid)
 RETURNS TABLE(status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me uuid;
  vis text;
  dv text;
begin
  me := auth.uid();
  if me is null then raise exception 'Not logged in'; end if;
  if p_target = me then return query select 'accepted'; end if;
  select profile_visibility, discovery_visibility
    into vis, dv
  from public.profiles
  where user_id = p_target;
  if lower(dv) = 'private' then
    raise exception 'This user cannot be followed';
  end if;
  if lower(vis) = 'public' then
    insert into public.profile_follows
      (follower_id, following_id, status, accepted_at)
    values (me, p_target, 'accepted', now())
    on conflict (follower_id, following_id)
    do update set status='accepted', accepted_at=now();
    perform public.create_notification(
      p_target, me, 'follow_accepted'
    );
    return query select 'accepted';
  else
    insert into public.profile_follows
      (follower_id, following_id, status)
    values (me, p_target, 'requested')
    on conflict (follower_id, following_id)
    do update set status='requested';
    perform public.create_notification(
      p_target, me, 'follow_request'
    );
    return query select 'requested';
  end if;
end
$function$
;
CREATE OR REPLACE FUNCTION public.respond_follow_request(p_follower uuid, p_action text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_me     uuid := auth.uid();
  v_result text;
BEGIN
  -- ✅ SECURITY: only the followee can respond
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  -- Validate action
  IF p_action NOT IN ('accept', 'reject') THEN
    RAISE EXCEPTION 'Invalid action: %', p_action;
  END IF;
  IF p_action = 'accept' THEN
    UPDATE public.profile_follows
    SET
      status     = 'accepted',
      updated_at = now()
    WHERE
      follower_id  = p_follower
      AND following_id = v_me        -- ✅ SECURITY: scoped to caller
      AND status   = 'requested';
    v_result := 'accepted';
  ELSE
    -- Rejection: remove the pending request entirely
    DELETE FROM public.profile_follows
    WHERE
      follower_id  = p_follower
      AND following_id = v_me;       -- ✅ SECURITY: scoped to caller
    v_result := 'rejected';
  END IF;
  RETURN json_build_object('status', v_result);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.run_cron_notifications()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  perform
    net.http_post(
      url := 'https://old-project.example/functions/v1/cron-notifications',
      body := '{}'::jsonb,
      headers := jsonb_build_object(
        'Content-Type', 'application/json'
      )
    );
end;
$function$
;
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
    p.country,
    p.avatar_path,
    p.profile_visibility
  FROM public.profiles p, safe_q
  WHERE safe_q.v <> ''
    AND p.discovery_visibility = 'public'
    AND (
      p.full_name ILIKE ('%' || safe_q.v || '%')
      OR p.handle  ILIKE (safe_q.v || '%')
      OR p.handle  ILIKE ('%' || safe_q.v || '%')
    )
  ORDER BY
    CASE WHEN p.handle ILIKE (safe_q.v || '%') THEN 0 ELSE 1 END,
    p.created_at DESC
  LIMIT GREATEST(COALESCE(lim, 30), 1)
$function$
;
CREATE OR REPLACE FUNCTION public.set_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  new.updated_at = now();
  return new;
end;
$function$
;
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
    p.country,
    p.avatar_path,
    p.profile_visibility
  from public.profiles p
  where p.discovery_visibility = 'public'
    and p.user_id <> auth.uid()
  order by random()
  limit greatest(coalesce(lim, 30), 1)
$function$
;
CREATE OR REPLACE FUNCTION public.unfollow(p_target uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  delete from public.profile_follows
  where follower_id = auth.uid()
    and following_id = p_target;
end
$function$
;
CREATE OR REPLACE FUNCTION public.update_handle(new_handle text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  uid uuid := auth.uid();
  current_updated timestamptz;
  nh text := lower(trim(new_handle));
begin
  if uid is null then
    raise exception 'Not authenticated';
  end if;
  if nh is null or length(nh) = 0 then
    raise exception 'Handle is required';
  end if;
  if not (nh ~ '^[a-z0-9][a-z0-9_]{2,19}$') then
    raise exception 'Invalid handle format';
  end if;
  select handle_updated_at into current_updated
  from public.profiles
  where user_id = uid;
  if current_updated is not null and current_updated > (now() - interval '14 days') then
    raise exception 'Handle can only be changed once every 14 days';
  end if;
  -- uniqueness
  if exists(select 1 from public.profiles where handle = nh and user_id <> uid) then
    raise exception 'Handle already taken';
  end if;
  update public.profiles
  set handle = nh,
      handle_updated_at = now()
  where user_id = uid;
end $function$
;
CREATE TRIGGER "send-social-push" AFTER INSERT ON public.notifications FOR EACH ROW EXECUTE FUNCTION supabase_functions.http_request();
CREATE TRIGGER trg_delete_follow_notifications AFTER DELETE ON public.profile_follows FOR EACH ROW EXECUTE FUNCTION public.fn_delete_follow_notifications();
CREATE TRIGGER trg_delete_like_notification AFTER DELETE ON public.post_likes FOR EACH ROW EXECUTE FUNCTION public.fn_delete_like_notification();
CREATE TRIGGER trg_notify_post_comment AFTER INSERT ON public.post_comments FOR EACH ROW EXECUTE FUNCTION public.notify_post_comment();
CREATE TRIGGER trg_notify_post_like AFTER INSERT ON public.post_likes FOR EACH ROW EXECUTE FUNCTION public.notify_post_like();
CREATE TRIGGER trg_profile_follows_block_undiscoverable BEFORE INSERT OR UPDATE OF following_id ON public.profile_follows FOR EACH ROW EXECUTE FUNCTION public.block_follow_if_undiscoverable();
CREATE TRIGGER trg_profile_follows_updated_at BEFORE UPDATE ON public.profile_follows FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_profiles_handle BEFORE INSERT OR UPDATE OF handle ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.ensure_profile_handle();
CREATE TRIGGER trg_profiles_updated_at BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
ALTER TABLE ONLY public.notification_prefs
    ADD CONSTRAINT notification_prefs_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_comment_likes
    ADD CONSTRAINT post_comment_likes_comment_id_fkey FOREIGN KEY (comment_id) REFERENCES public.post_comments(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_comment_likes
    ADD CONSTRAINT post_comment_likes_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_comments
    ADD CONSTRAINT post_comments_parent_comment_id_fkey FOREIGN KEY (parent_comment_id) REFERENCES public.post_comments(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_comments
    ADD CONSTRAINT post_comments_post_id_fkey FOREIGN KEY (post_id) REFERENCES public.posts(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_comments
    ADD CONSTRAINT post_comments_reply_to_comment_id_fkey FOREIGN KEY (reply_to_comment_id) REFERENCES public.post_comments(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.post_comments
    ADD CONSTRAINT post_comments_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(user_id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_likes
    ADD CONSTRAINT post_likes_post_id_fkey FOREIGN KEY (post_id) REFERENCES public.posts(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_likes
    ADD CONSTRAINT post_likes_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.post_workout_shares
    ADD CONSTRAINT post_workout_shares_post_id_fkey FOREIGN KEY (post_id) REFERENCES public.posts(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.posts
    ADD CONSTRAINT posts_author_id_fkey FOREIGN KEY (author_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.profile_follows
    ADD CONSTRAINT profile_follows_follower_fkey FOREIGN KEY (follower_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.profile_follows
    ADD CONSTRAINT profile_follows_following_fkey FOREIGN KEY (following_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.push_devices
    ADD CONSTRAINT push_devices_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.push_tokens
    ADD CONSTRAINT push_tokens_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
CREATE POLICY "comment author can delete" ON public.post_comments FOR DELETE USING ((auth.uid() = user_id));
CREATE POLICY "delete own workout share payload" ON public.post_workout_shares FOR DELETE USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY delete_comment_own_or_post_owner ON public.post_comments FOR DELETE USING (((auth.uid() = user_id) OR (EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_comments.post_id) AND (p.author_id = auth.uid()))))));
CREATE POLICY "like post" ON public.post_likes FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY notif_select_own ON public.notifications FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY notif_update_own ON public.notifications FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));
ALTER TABLE public.notification_prefs ENABLE ROW LEVEL SECURITY;
CREATE POLICY notification_prefs_insert_own ON public.notification_prefs FOR INSERT TO authenticated WITH CHECK ((auth.uid() = user_id));
CREATE POLICY notification_prefs_select_own ON public.notification_prefs FOR SELECT TO authenticated USING ((auth.uid() = user_id));
CREATE POLICY notification_prefs_service_select ON public.notification_prefs FOR SELECT TO service_role USING (true);
CREATE POLICY notification_prefs_update_own ON public.notification_prefs FOR UPDATE TO authenticated USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
CREATE POLICY notifications_insert_none ON public.notifications FOR INSERT TO authenticated WITH CHECK (false);
CREATE POLICY notifications_select_own ON public.notifications FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY notifications_update_own ON public.notifications FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));
CREATE POLICY pf_delete ON public.profile_follows FOR DELETE USING (((auth.uid() = follower_id) OR (auth.uid() = following_id)));
CREATE POLICY pf_insert ON public.profile_follows FOR INSERT WITH CHECK ((auth.uid() = follower_id));
CREATE POLICY pf_select ON public.profile_follows FOR SELECT USING (((auth.uid() = follower_id) OR (auth.uid() = following_id)));
CREATE POLICY pf_update ON public.profile_follows FOR UPDATE USING ((auth.uid() = following_id)) WITH CHECK ((auth.uid() = following_id));
CREATE POLICY "post owner can delete comments" ON public.post_comments FOR DELETE USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_comments.post_id) AND (p.author_id = auth.uid())))));
ALTER TABLE public.post_comment_likes ENABLE ROW LEVEL SECURITY;
CREATE POLICY post_comment_likes_delete_own ON public.post_comment_likes FOR DELETE TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY post_comment_likes_insert_own ON public.post_comment_likes FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY post_comment_likes_select_all ON public.post_comment_likes FOR SELECT TO authenticated USING (true);
ALTER TABLE public.post_comments ENABLE ROW LEVEL SECURITY;
CREATE POLICY post_comments_delete_own ON public.post_comments FOR DELETE TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY post_comments_insert_own ON public.post_comments FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY post_comments_select_all ON public.post_comments FOR SELECT TO authenticated USING (true);
CREATE POLICY post_comments_update_own ON public.post_comments FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));
ALTER TABLE public.post_likes ENABLE ROW LEVEL SECURITY;
CREATE POLICY post_likes_delete_own ON public.post_likes FOR DELETE TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY post_likes_insert_own ON public.post_likes FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY post_likes_select_all ON public.post_likes FOR SELECT TO authenticated USING (true);
ALTER TABLE public.post_workout_shares ENABLE ROW LEVEL SECURITY;
CREATE POLICY post_workout_shares_delete_own_post ON public.post_workout_shares FOR DELETE TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY post_workout_shares_insert_own_post ON public.post_workout_shares FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY post_workout_shares_select_own_post ON public.post_workout_shares FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY post_workout_shares_update_own_post ON public.post_workout_shares FOR UPDATE TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid()))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
ALTER TABLE public.posts ENABLE ROW LEVEL SECURITY;
CREATE POLICY posts_delete_owner ON public.posts FOR DELETE USING ((auth.uid() = author_id));
CREATE POLICY posts_insert_own ON public.posts FOR INSERT WITH CHECK ((author_id = auth.uid()));
CREATE POLICY posts_insert_owner ON public.posts FOR INSERT WITH CHECK ((auth.uid() = author_id));
CREATE POLICY posts_no_direct_select ON public.posts FOR SELECT TO authenticated USING (false);
CREATE POLICY posts_owner_delete ON public.posts FOR DELETE TO authenticated USING ((auth.uid() = author_id));
CREATE POLICY posts_owner_insert ON public.posts FOR INSERT TO authenticated WITH CHECK ((auth.uid() = author_id));
CREATE POLICY posts_owner_update ON public.posts FOR UPDATE TO authenticated USING ((auth.uid() = author_id)) WITH CHECK ((auth.uid() = author_id));
CREATE POLICY posts_select_feed ON public.posts FOR SELECT TO authenticated USING (((author_id = auth.uid()) OR (COALESCE(visibility, 'public'::text) = 'public'::text) OR (EXISTS ( SELECT 1
   FROM public.profile_follows f
  WHERE ((f.follower_id = auth.uid()) AND (f.following_id = posts.author_id) AND (f.status = 'accepted'::public.follow_status))))));
CREATE POLICY posts_select_own ON public.posts FOR SELECT USING ((author_id = auth.uid()));
CREATE POLICY posts_select_public_or_owner ON public.posts FOR SELECT USING (((visibility = 'public'::text) OR (auth.uid() = author_id)));
CREATE POLICY posts_update_owner ON public.posts FOR UPDATE USING ((auth.uid() = author_id)) WITH CHECK ((auth.uid() = author_id));
ALTER TABLE public.profile_follows ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "profiles: insert own" ON public.profiles FOR INSERT WITH CHECK ((auth.uid() = user_id));
CREATE POLICY "profiles: select own" ON public.profiles FOR SELECT USING ((auth.uid() = user_id));
CREATE POLICY "profiles: update own" ON public.profiles FOR UPDATE USING ((auth.uid() = user_id));
CREATE POLICY profiles_delete_own ON public.profiles FOR DELETE USING ((auth.uid() = user_id));
CREATE POLICY profiles_insert_own ON public.profiles FOR INSERT WITH CHECK ((auth.uid() = user_id));
CREATE POLICY profiles_select_own ON public.profiles FOR SELECT TO authenticated USING ((auth.uid() = user_id));
CREATE POLICY profiles_update_own ON public.profiles FOR UPDATE USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));
ALTER TABLE public.push_devices ENABLE ROW LEVEL SECURITY;
CREATE POLICY push_devices_delete_own ON public.push_devices FOR DELETE TO authenticated USING ((auth.uid() = user_id));
CREATE POLICY push_devices_insert_own ON public.push_devices FOR INSERT TO authenticated WITH CHECK ((auth.uid() = user_id));
CREATE POLICY push_devices_select_own ON public.push_devices FOR SELECT TO authenticated USING ((auth.uid() = user_id));
CREATE POLICY push_devices_update_own ON public.push_devices FOR UPDATE TO authenticated USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));
ALTER TABLE public.push_tokens ENABLE ROW LEVEL SECURITY;
CREATE POLICY pws_delete_own ON public.post_workout_shares FOR DELETE TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY pws_delete_owner_via_post ON public.post_workout_shares FOR DELETE USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY pws_insert_own ON public.post_workout_shares FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY pws_insert_owner_via_post ON public.post_workout_shares FOR INSERT WITH CHECK ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY pws_no_direct_select ON public.post_workout_shares FOR SELECT TO authenticated USING (false);
CREATE POLICY pws_owner_delete ON public.post_workout_shares FOR DELETE TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY pws_owner_insert ON public.post_workout_shares FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND (p.author_id = auth.uid())))));
CREATE POLICY pws_select_feed ON public.post_workout_shares FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND ((p.author_id = auth.uid()) OR (COALESCE(p.visibility, 'public'::text) = 'public'::text) OR (EXISTS ( SELECT 1
           FROM public.profile_follows f
          WHERE ((f.follower_id = auth.uid()) AND (f.following_id = p.author_id) AND (f.status = 'accepted'::public.follow_status)))))))));
CREATE POLICY pws_select_public_or_owner ON public.post_workout_shares FOR SELECT USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND ((p.visibility = 'public'::text) OR (p.author_id = auth.uid()))))));
CREATE POLICY pws_select_visible ON public.post_workout_shares FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.posts p
  WHERE ((p.id = post_workout_shares.post_id) AND ((p.author_id = auth.uid()) OR (COALESCE(p.visibility, 'public'::text) = 'public'::text) OR (EXISTS ( SELECT 1
           FROM public.profile_follows f
          WHERE ((f.follower_id = auth.uid()) AND (f.following_id = p.author_id) AND (f.status = 'accepted'::public.follow_status)))))))));
CREATE POLICY "read likes" ON public.post_likes FOR SELECT TO authenticated USING (true);
CREATE POLICY "read own prefs" ON public.notification_prefs FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY "unlike post" ON public.post_likes FOR DELETE TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY "update own prefs" ON public.notification_prefs FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));
CREATE POLICY "upsert own prefs" ON public.notification_prefs FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY "user manages own devices" ON public.push_devices USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));
CREATE POLICY "users manage own tokens" ON public.push_tokens USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));
CREATE POLICY workout_shares_insert_own ON public.post_workout_shares FOR INSERT WITH CHECK ((post_id IN ( SELECT posts.id
   FROM public.posts
  WHERE (posts.author_id = auth.uid()))));
CREATE POLICY workout_shares_select_own ON public.post_workout_shares FOR SELECT USING ((post_id IN ( SELECT posts.id
   FROM public.posts
  WHERE (posts.author_id = auth.uid()))));
GRANT ALL ON TABLE public.notification_prefs TO anon;
GRANT ALL ON TABLE public.notification_prefs TO authenticated;
GRANT ALL ON TABLE public.notification_prefs TO service_role;
GRANT ALL ON TABLE public.notifications TO anon;
GRANT ALL ON TABLE public.notifications TO authenticated;
GRANT ALL ON TABLE public.notifications TO service_role;
GRANT ALL ON TABLE public.post_comments TO anon;
GRANT ALL ON TABLE public.post_comments TO authenticated;
GRANT ALL ON TABLE public.post_comments TO service_role;
GRANT ALL ON TABLE public.post_comment_counts TO anon;
GRANT ALL ON TABLE public.post_comment_counts TO authenticated;
GRANT ALL ON TABLE public.post_comment_counts TO service_role;
GRANT ALL ON TABLE public.post_comment_likes TO anon;
GRANT ALL ON TABLE public.post_comment_likes TO authenticated;
GRANT ALL ON TABLE public.post_comment_likes TO service_role;
GRANT ALL ON TABLE public.post_likes TO anon;
GRANT ALL ON TABLE public.post_likes TO authenticated;
GRANT ALL ON TABLE public.post_likes TO service_role;
GRANT ALL ON TABLE public.post_workout_shares TO anon;
GRANT ALL ON TABLE public.post_workout_shares TO authenticated;
GRANT ALL ON TABLE public.post_workout_shares TO service_role;
GRANT ALL ON TABLE public.posts TO anon;
GRANT ALL ON TABLE public.posts TO authenticated;
GRANT ALL ON TABLE public.posts TO service_role;
GRANT ALL ON TABLE public.profile_follows TO anon;
GRANT ALL ON TABLE public.profile_follows TO authenticated;
GRANT ALL ON TABLE public.profile_follows TO service_role;
GRANT ALL ON TABLE public.profiles TO authenticated;
GRANT ALL ON TABLE public.profiles TO service_role;
GRANT UPDATE(full_name) ON TABLE public.profiles TO authenticated;
GRANT UPDATE(height_cm) ON TABLE public.profiles TO authenticated;
GRANT UPDATE(birthdate) ON TABLE public.profiles TO authenticated;
GRANT UPDATE(country) ON TABLE public.profiles TO authenticated;
GRANT UPDATE(sex) ON TABLE public.profiles TO authenticated;
GRANT UPDATE(updated_at) ON TABLE public.profiles TO authenticated;
GRANT ALL ON TABLE public.public_profiles TO service_role;
GRANT SELECT ON TABLE public.public_profiles TO authenticated;
GRANT ALL ON TABLE public.push_devices TO anon;
GRANT ALL ON TABLE public.push_devices TO authenticated;
GRANT ALL ON TABLE public.push_devices TO service_role;
GRANT ALL ON TABLE public.push_tokens TO anon;
GRANT ALL ON TABLE public.push_tokens TO authenticated;
GRANT ALL ON TABLE public.push_tokens TO service_role;
reset role;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();
create policy avatars_read_authenticated on storage.objects for SELECT to authenticated using ((bucket_id = 'avatars'::text));
create policy avatars_delete_own on storage.objects for DELETE to public using (((auth.uid())::text = (storage.foldername(name))[1]));
create policy avatars_insert_own on storage.objects for INSERT to public with check (((auth.uid())::text = (storage.foldername(name))[1]));
create policy avatars_select_own on storage.objects for SELECT to public using (((auth.uid())::text = (storage.foldername(name))[1]));
create policy "avatars_select_public 1oj01fe_0" on storage.objects for SELECT to public using (true);
create policy avatars_update_own on storage.objects for UPDATE to public using (((auth.uid())::text = (storage.foldername(name))[1])) with check (((auth.uid())::text = (storage.foldername(name))[1]));
reset check_function_bodies;

-- ===== Some people who were there before the migration
insert into auth.users(id) select ('00000000-0000-4000-8000-00000000000' || n)::uuid from generate_series(1, 5) n;
update public.profiles set full_name = v.name, handle_updated_at = null, handle = v.handle, profile_visibility = v.vis, birthdate = '1990-01-01'
from (values (1, 'Ann', 'ann', 'public'), (2, 'Ben', 'ben', 'public'), (3, 'Cas', 'cas', 'private'), (4, 'Dee', 'dee', 'public'), (5, 'Mod', 'moderator', 'public')) v(n, name, handle, vis)
where user_id = ('00000000-0000-4000-8000-00000000000' || v.n)::uuid;
insert into public.admins values ('00000000-0000-4000-8000-000000000005');
insert into public.notification_prefs(user_id, push_comments) values ('00000000-0000-4000-8000-000000000004', false);
