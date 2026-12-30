-- Progressa social: one set of rules for who sees what, and blocks, mutes, reports, mentions,
-- photos and push. See "Social" in ../README.md for the dry run and the order of release.
--
-- The rules live in schema `social`, which the API does not expose. The policies, the functions the
-- old app (1.6.2) uses and the new social_* functions all ask the same few functions there:
--   can_view_post     who may read a post, and with it its likes, comments, workout and photo
--   can_view_profile  who may open a profile and its lists
--   hidden_user       a block in either direction, or a suspended account
-- A public post of a private account is for its followers. "friends" means: both follow each other.
begin;
set local lock_timeout = '5s';

-- Everything new belongs to postgres, as in the rest of the database, whoever runs this.
create schema social authorization postgres;
set local role postgres;

revoke all on schema social from public;
grant usage on schema social to authenticated, service_role;

-- ===== New columns and tables

alter table public.posts add column hidden_at timestamptz, add column photo_path text;
alter table public.posts add constraint posts_photo_own_folder
  check (photo_path is null or (photo_path like author_id::text || '/%' and char_length(photo_path) <= 200));
alter table public.post_comments add column hidden_at timestamptz;
alter table public.notifications
  add column pushed_at timestamptz, add column push_claimed_at timestamptz, add column push_attempts integer not null default 0;
create index notifications_post_idx on public.notifications (post_id) where post_id is not null;
create index notifications_comment_idx on public.notifications (comment_id) where comment_id is not null;
create index notifications_to_push_idx on public.notifications (created_at) where pushed_at is null;
create index posts_created_idx on public.posts (created_at desc, id desc);
create unique index posts_photo_idx on public.posts (photo_path) where photo_path is not null;

alter table public.notification_prefs
  add column push_replies boolean not null default true,
  add column push_mentions boolean not null default true,
  add column push_follow_requests boolean not null default true;
-- Who had turned a kind off, does not get the kinds that are split off from it.
update public.notification_prefs
  set push_replies = push_comments, push_mentions = push_comments, push_follow_requests = push_new_followers
  where not push_comments or not push_new_followers;

create table social.blocks (
  blocker_id uuid not null references auth.users(id) on delete cascade,
  blocked_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id), check (blocker_id <> blocked_id)
);
create index blocks_blocked_idx on social.blocks (blocked_id);

create table social.mutes (
  muter_id uuid not null references auth.users(id) on delete cascade,
  muted_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (muter_id, muted_id), check (muter_id <> muted_id)
);
create index mutes_muted_idx on social.mutes (muted_id);

create table social.suspensions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table social.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid references auth.users(id) on delete set null,
  reported_id uuid not null references auth.users(id) on delete cascade,
  target_type text not null check (target_type in ('post', 'comment', 'user')),
  target_id uuid not null,
  post_id uuid references public.posts(id) on delete set null,
  comment_id uuid references public.post_comments(id) on delete set null,
  reason text not null check (reason in ('spam', 'harassment', 'hate', 'sexual', 'violence', 'self_harm', 'other')),
  details text check (char_length(details) <= 1000),
  reported_text text, -- as it was, in case it is edited or deleted
  status text not null default 'open' check (status in ('open', 'hidden', 'dismissed')),
  created_at timestamptz not null default now(),
  handled_at timestamptz,
  handled_by uuid references auth.users(id) on delete set null
);
create unique index reports_one_open_idx on social.reports (reporter_id, target_type, target_id) where status = 'open';
create index reports_target_idx on social.reports (target_type, target_id);
create index reports_reported_idx on social.reports (reported_id);
create index reports_status_idx on social.reports (status, created_at desc);
create index reports_post_idx on social.reports (post_id);
create index reports_comment_idx on social.reports (comment_id);

-- Apple's device tokens. push_devices and push_tokens hold Firebase tokens of the old app.
create table social.push_tokens (
  token text primary key check (token ~ '^[0-9a-f]{64,200}$'),
  user_id uuid not null references auth.users(id) on delete cascade,
  environment text not null check (environment in ('production', 'sandbox')),
  updated_at timestamptz not null default now()
);
create index push_tokens_user_idx on social.push_tokens (user_id);

-- ===== The rules

create function social.blocked(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from social.blocks where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a));
$$;

create function social.suspended(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from social.suspensions where user_id = p_user);
$$;

create function social.hidden_user(p_viewer uuid, p_other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_viewer is distinct from p_other and (social.blocked(p_viewer, p_other) or social.suspended(p_other));
$$;

create function social.muted(p_viewer uuid, p_other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from social.mutes where muter_id = p_viewer and muted_id = p_other);
$$;

create function social.follows(p_follower uuid, p_target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profile_follows
    where follower_id = p_follower and following_id = p_target and status = 'accepted');
$$;

create function social.can_view_profile(p_viewer uuid, p_target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(p_viewer = p_target or (
    p_viewer is not null and not social.hidden_user(p_viewer, p_target) and (
      exists (select 1 from public.profiles where user_id = p_target and lower(coalesce(profile_visibility, 'private')) = 'public')
      or social.follows(p_viewer, p_target))), false);
$$;

create function social.can_view_post(p_viewer uuid, p_author uuid, p_visibility text, p_hidden_at timestamptz) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(p_viewer = p_author or (
    p_viewer is not null and p_hidden_at is null and case coalesce(p_visibility, 'public')
      when 'public' then social.can_view_profile(p_viewer, p_author)
      when 'friends' then not social.hidden_user(p_viewer, p_author)
        and social.follows(p_viewer, p_author) and social.follows(p_author, p_viewer)
      else false
    end), false);
$$;

create function social.can_view_post(p_viewer uuid, p_post uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select social.can_view_post(p_viewer, author_id, visibility, hidden_at) from public.posts where id = p_post), false);
$$;

-- A comment is there for its author, and for who may read the post and not blocked its author.
create function social.can_view_comment(p_viewer uuid, p_comment uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select c.user_id = p_viewer or (c.hidden_at is null
      and social.can_view_post(p_viewer, c.post_id) and not social.hidden_user(p_viewer, c.user_id))
    from public.post_comments c where c.id = p_comment), false);
$$;

create function social.can_comment(p_user uuid, p_post uuid, p_parent uuid, p_reply_to uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select social.can_view_post(p_user, p_post) and not exists (
    select 1 from unnest(array[p_parent, p_reply_to]) t(id)
    where t.id is not null and not exists (
      select 1 from public.post_comments c where c.id = t.id and c.post_id = p_post and social.can_view_comment(p_user, c.id)));
$$;

create function social.is_minor(p_birthdate date) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(p_birthdate > (current_date - interval '16 years')::date, false);
$$;

create function social.can_suggest(p_viewer uuid, p_other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not social.hidden_user(p_viewer, p_other) and not social.muted(p_viewer, p_other)
    and not exists (select 1 from public.profile_follows where follower_id = p_viewer and following_id = p_other)
    and exists (select 1 from public.profiles where user_id = p_other and discovery_visibility = 'public'
      and nullif(trim(full_name), '') is not null and not social.is_minor(birthdate));
$$;

create function social.is_moderator(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = p_user);
$$;

create function social.can_view_photo(p_viewer uuid, p_path text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.posts p where p.photo_path = p_path and (
    social.can_view_post(p_viewer, p.author_id, p.visibility, p.hidden_at)
    or (social.is_moderator(p_viewer) and exists (select 1 from social.reports r where r.post_id = p.id))));
$$;

-- The versions other parts of the database use. The two-argument one answers for the caller only.
create or replace function public.can_view_profile(p_target uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select social.can_view_profile(auth.uid(), p_target);
$$;
create or replace function public.can_view_profile(p_viewer uuid, p_target uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select (auth.uid() is null or auth.uid() is not distinct from p_viewer) and social.can_view_profile(p_viewer, p_target);
$$;

-- ===== What a client may not write, whichever way it comes in

create function social.guard_row() returns trigger
language plpgsql set search_path = '' as $$
declare
  client boolean := current_user in ('anon', 'authenticated');
begin
  if tg_op = 'INSERT' and tg_table_name <> 'notifications' and auth.uid() is not null and social.suspended(auth.uid()) then
    raise exception 'Your account cannot do this right now' using errcode = '42501';
  end if;
  if not client then return new; end if;
  if tg_table_name in ('posts', 'post_comments') then
    if tg_op = 'INSERT' then
      new.hidden_at := null;
      new.created_at := least(coalesce(new.created_at, now()), now()); -- a later date would stay on top
    else
      new.id := old.id; new.created_at := old.created_at; new.hidden_at := old.hidden_at;
      if tg_table_name = 'posts' then
        new.author_id := old.author_id; new.type := old.type;
      else
        new.user_id := old.user_id; new.post_id := old.post_id;
        new.parent_comment_id := old.parent_comment_id; new.reply_to_comment_id := old.reply_to_comment_id;
      end if;
    end if;
  elsif tg_table_name = 'profile_follows' then
    if tg_op = 'UPDATE' then
      new.follower_id := old.follower_id; new.following_id := old.following_id; new.created_at := old.created_at;
      if old.status = 'accepted' then new.status := old.status; new.accepted_at := old.accepted_at;
      elsif new.status = 'accepted' then new.accepted_at := now(); end if;
    end if;
  elsif tg_table_name = 'notifications' then
    old.read_at := new.read_at; old.handled_at := new.handled_at; old.handled_action := new.handled_action;
    return old;
  end if;
  return new;
end $$;
create trigger social_guard before insert or update on public.posts for each row execute function social.guard_row();
create trigger social_guard before insert or update on public.post_comments for each row execute function social.guard_row();
create trigger social_guard before insert or update on public.profile_follows for each row execute function social.guard_row();
create trigger social_guard before insert on public.post_likes for each row execute function social.guard_row();
create trigger social_guard before insert on public.post_comment_likes for each row execute function social.guard_row();
create trigger social_guard before update on public.notifications for each row execute function social.guard_row();

-- The same answer for a block as for someone who cannot be found, so a block does not show.
create or replace function public.block_follow_if_undiscoverable() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare dv text;
begin
  if tg_op = 'UPDATE' and new.following_id = old.following_id then return new; end if;
  select discovery_visibility into dv from public.profiles where user_id = new.following_id;
  if dv is null then raise exception 'Target profile not found'; end if;
  if lower(dv) = 'private' or social.hidden_user(new.follower_id, new.following_id) then
    raise exception 'This user cannot be followed';
  end if;
  return new;
end $$;

-- ===== Private by default

alter table public.profiles alter column profile_visibility set default 'private';

-- Under 16: private when the account is made and when the birth date is filled in. It stays a
-- default: the person can still choose to be public afterwards.
create function social.protect_minor() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if social.is_minor(new.birthdate) then
    if tg_op = 'UPDATE' then
      if old.birthdate is distinct from new.birthdate then new.profile_visibility := 'private'; end if;
    -- The app saves with an upsert, which also comes past here for a profile that exists.
    elsif not exists (select 1 from public.profiles where user_id = new.user_id) then
      new.profile_visibility := 'private';
    end if;
  end if;
  return new;
end $$;
create trigger social_protect_minor before insert or update of birthdate on public.profiles
  for each row execute function social.protect_minor();

-- ===== Notifications

-- The only way a social notification is made.
create function social.notify(p_user uuid, p_actor uuid, p_type text, p_post uuid default null, p_comment uuid default null, p_payload jsonb default '{}')
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_user is null or p_user = p_actor or social.hidden_user(p_user, p_actor) or social.muted(p_user, p_actor) then return; end if;
  if p_post is not null and not social.can_view_post(p_user, p_post) then return; end if;
  insert into public.notifications (user_id, actor_id, type, post_id, comment_id, payload)
  values (p_user, p_actor, p_type, p_post, p_comment, coalesce(p_payload, '{}'));
end $$;

-- @handle in a post or comment. Nobody is told twice about the same text, also after an edit.
create function social.notify_mentions(p_actor uuid, p_text text, p_post uuid, p_comment uuid, p_told uuid[] default '{}')
returns void language plpgsql security definer set search_path = '' as $$
declare target uuid;
begin
  for target in
    select pr.user_id from public.profiles pr
    where lower(pr.handle) in (
      select lower(m[1]) from regexp_matches(coalesce(p_text, ''), '(?:^|[^A-Za-z0-9_@.])@([A-Za-z0-9][A-Za-z0-9_]{2,19})(?![A-Za-z0-9_])', 'g') m limit 10)
      and not (pr.user_id = any(p_told))
      and not exists (select 1 from public.notifications n where n.user_id = pr.user_id and n.type = 'mention'
        and n.post_id = p_post and n.comment_id is not distinct from p_comment)
  loop
    perform social.notify(target, p_actor, 'mention', p_post, p_comment, jsonb_build_object(
      'message', case when p_comment is null then 'mentioned you in a post' else 'mentioned you in a comment' end,
      'text_preview', left(p_text, 120)));
  end loop;
end $$;

create function social.post_mentions() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform social.notify_mentions(new.author_id, new.text, new.id, null);
  return new;
end $$;
create trigger social_post_mentions after insert or update of text on public.posts
  for each row execute function social.post_mentions();

create function social.comment_edited() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform social.notify_mentions(new.user_id, new.text, new.post_id, new.id);
  return new;
end $$;
create trigger social_comment_edited after update of text on public.post_comments
  for each row execute function social.comment_edited();

create or replace function public.notify_post_comment() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare
  preview text := left(coalesce(new.text, ''), 120);
  owner uuid;
  answered uuid[];
  target uuid;
begin
  select author_id into owner from public.posts where id = new.post_id;
  select coalesce(array_agg(distinct user_id), '{}') into answered from public.post_comments
    where id in (new.parent_comment_id, new.reply_to_comment_id);
  foreach target in array answered loop
    perform social.notify(target, new.user_id, 'comment_reply', new.post_id, new.id, jsonb_build_object(
      'text_preview', preview, 'parent_comment_id', new.parent_comment_id));
  end loop;
  if not owner = any(answered) then
    perform social.notify(owner, new.user_id, 'post_comment', new.post_id, new.id, jsonb_build_object('text_preview', preview));
  end if;
  perform social.notify_mentions(new.user_id, new.text, new.post_id, new.id, answered || owner);
  return new;
end $$;

create or replace function public.notify_post_like() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  perform social.notify((select author_id from public.posts where id = new.post_id), new.user_id, 'post_like', new.post_id, null,
    jsonb_build_object('message', 'liked your post'));
  return new;
end $$;

create function social.comment_like_changed() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c record;
begin
  if tg_op = 'DELETE' then
    delete from public.notifications where type = 'comment_like' and actor_id = old.user_id and comment_id = old.comment_id;
    return old;
  end if;
  select user_id, post_id, text into c from public.post_comments where id = new.comment_id;
  perform social.notify(c.user_id, new.user_id, 'comment_like', c.post_id, new.comment_id,
    jsonb_build_object('message', 'liked your comment', 'text_preview', left(c.text, 120)));
  return new;
end $$;
create trigger social_comment_like after insert or delete on public.post_comment_likes
  for each row execute function social.comment_like_changed();

-- A notification about something that is gone leads nowhere.
create function social.forget_notifications() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'posts' then delete from public.notifications where post_id = old.id;
  else delete from public.notifications where comment_id = old.id; end if;
  return null;
end $$;
create trigger social_post_gone after delete on public.posts for each row execute function social.forget_notifications();
create trigger social_comment_gone after delete on public.post_comments for each row execute function social.forget_notifications();
create trigger social_post_hidden after update of hidden_at on public.posts for each row
  when (old.hidden_at is null and new.hidden_at is not null) execute function social.forget_notifications();
create trigger social_comment_hidden after update of hidden_at on public.post_comments for each row
  when (old.hidden_at is null and new.hidden_at is not null) execute function social.forget_notifications();

create or replace function public.fn_delete_follow_notifications() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  delete from public.notifications
  where (type in ('follow_request', 'follow_accepted') and actor_id = old.follower_id and user_id = old.following_id)
     or (type in ('follow_approved', 'follow_accepted') and actor_id = old.following_id and user_id = old.follower_id);
  return old;
end $$;

-- The old app makes notifications for itself with this (an imported workout). It could also make
-- any notification for anyone; for others it now does nothing, so the old app does not fail.
create or replace function public.create_notification(p_user_id uuid, p_actor_id uuid, p_type text, p_payload jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if auth.uid() is not null and (p_user_id is distinct from auth.uid() or coalesce(p_actor_id, auth.uid()) <> auth.uid()
    or p_type in ('follow_request', 'follow_accepted', 'follow_approved', 'post_like', 'comment_like', 'post_comment', 'comment_reply', 'mention', 'moderation_report')) then
    return;
  end if;
  insert into public.notifications (user_id, actor_id, type, payload)
  values (p_user_id, p_actor_id, p_type, coalesce(p_payload, '{}'::jsonb));
end $$;

-- Both sent every notification to the old Supabase project. The Quantivita server sends push now.
drop trigger if exists "send-social-push" on public.notifications;
drop function if exists public.run_cron_notifications();

-- ===== Following

create or replace function public.request_follow(p_target uuid) returns table(status text)
language plpgsql security definer set search_path to 'public' as $$
declare
  me uuid := auth.uid();
  now_status public.follow_status;
  wanted public.follow_status;
begin
  if me is null then raise exception 'Not logged in'; end if;
  if p_target = me then return query select 'accepted'; return; end if;
  select case when lower(pr.profile_visibility) = 'public' then 'accepted' else 'requested' end::public.follow_status
    into wanted from public.profiles pr where pr.user_id = p_target;
  select f.status into now_status from public.profile_follows f where f.follower_id = me and f.following_id = p_target for update;
  -- Asking again never takes back an approval, and does not notify again.
  if now_status = 'accepted' or now_status = wanted then return query select now_status::text; return; end if;
  insert into public.profile_follows as f (follower_id, following_id, status, accepted_at)
  values (me, p_target, wanted, case when wanted = 'accepted' then now() end)
  on conflict (follower_id, following_id) do update set status = excluded.status, accepted_at = excluded.accepted_at;
  -- To the old app 'follow_accepted' reads "started following you".
  perform social.notify(p_target, me, case when wanted = 'accepted' then 'follow_accepted' else 'follow_request' end);
  return query select wanted::text;
end $$;

create or replace function public.respond_follow_request(p_follower uuid, p_action text) returns json
language plpgsql security definer set search_path to 'public' as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'Not authenticated'; end if;
  if p_action is null or p_action not in ('accept', 'reject') then raise exception 'Invalid action: %', p_action; end if;
  if p_action = 'reject' then
    delete from public.profile_follows where follower_id = p_follower and following_id = me;
    return json_build_object('status', 'rejected');
  end if;
  update public.profile_follows set status = 'accepted', accepted_at = now()
    where follower_id = p_follower and following_id = me and status = 'requested';
  if found then
    update public.notifications set handled_at = now(), handled_action = 'accepted', read_at = coalesce(read_at, now())
      where user_id = me and actor_id = p_follower and type = 'follow_request' and handled_at is null;
    perform social.notify(p_follower, me, 'follow_approved', null, null, jsonb_build_object('message', 'accepted your follow request'));
  end if;
  return json_build_object('status', 'accepted');
end $$;

-- is_friend and is_locked, for both functions the old app has for this.
create or replace function public.get_profile_view(target_user uuid)
returns table(user_id uuid, full_name text, avatar_path text, profile_visibility text, is_following boolean, is_followed_by boolean, is_friend boolean, is_locked boolean)
language sql stable security definer set search_path to 'public' as $$
  select p.user_id, coalesce(nullif(trim(p.full_name), ''), 'User'), nullif(trim(p.avatar_path), ''), p.profile_visibility,
    f.a, f.b, f.a and f.b, not social.can_view_profile(auth.uid(), p.user_id)
  from public.profiles p, lateral (select social.follows(auth.uid(), p.user_id) as a, social.follows(p.user_id, auth.uid()) as b) f
  where p.user_id = target_user and auth.uid() is not null and not social.hidden_user(auth.uid(), p.user_id);
$$;
create or replace function public.get_profile_card(target_user uuid)
returns table(user_id uuid, full_name text, avatar_path text, profile_visibility text, is_following boolean, is_followed_by boolean, is_friend boolean, is_locked boolean)
language sql stable security definer set search_path to 'public' as $$
  select * from public.get_profile_view(target_user);
$$;

-- ===== The other functions of the old app: same signatures and rows, but only what may be seen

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
    ws.snapshot::text
  from public.posts p
  join scope s on s.uid = p.author_id
  left join public.profiles pr on pr.user_id = p.author_id
  left join public.post_workout_shares ws on ws.post_id = p.id
  where
    social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
    and not social.muted(auth.uid(), p.author_id)
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit greatest(1, least(p_lim, 100));
$function$;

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
      and social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
      and not social.muted(auth.uid(), p.author_id)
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
$function$;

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
      and social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
      and not social.muted(auth.uid(), p.author_id)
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
    ws.snapshot::text as workout_snapshot,
    ws.workout_id,
    ws.workout_title
  from base b
  join profiles pr on pr.user_id = b.author_id
  left join post_workout_shares ws on ws.post_id = b.id
  order by
    b.like_count desc,
    b.created_at desc
  limit p_lim;
$function$;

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
    ws.snapshot::text as workout_snapshot,
    ws.workout_id,
    ws.workout_title
  from posts p
  join profiles pr on pr.user_id = p.author_id
  left join post_workout_shares ws on ws.post_id = p.id
  where
    (p_before is null or p.created_at < p_before)
    and social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
    and not social.muted(auth.uid(), p.author_id)
  order by p.created_at desc
  limit p_lim;
$function$;

CREATE OR REPLACE FUNCTION public.list_following_feed_posts(p_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_lim integer DEFAULT 20)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, author_full_name text, author_handle text, author_avatar_path text, workout_id uuid, workout_title text, snapshot jsonb)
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
    and social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
    and not social.muted(auth.uid(), p.author_id)
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit p_lim;
$function$;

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
    and social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
    and not social.muted(auth.uid(), p.author_id)
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit p_limit;
$function$;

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
  -- Only the author's own workout: the share row is written by the client.
  JOIN workouts w ON w.id = pws.workout_id AND w.user_id = p.author_id
  LEFT JOIN workout_health_metadata hm ON hm.workout_id = w.id
  WHERE p.id = ANY(p_post_ids)
    AND social.can_view_post(v_me, p.author_id, p.visibility, p.hidden_at);
END;
$function$;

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
    and social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
  order by p.created_at desc
  limit greatest(coalesce(p_lim, 30), 1);
$function$;

CREATE OR REPLACE FUNCTION public.list_posts_for_public_profile(p_profile_uid uuid, p_lim integer)
 RETURNS TABLE(id uuid, author_id uuid, type text, text text, rich_delta jsonb, visibility text, created_at timestamp with time zone, workout_id uuid, workout_title text, snapshot text, like_count integer, viewer_has_liked boolean, comments_count integer)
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
    w.snapshot::text,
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
    and social.can_view_post(auth.uid(), p.author_id, p.visibility, p.hidden_at)
  order by p.created_at desc
  limit p_lim;
$function$;

CREATE OR REPLACE FUNCTION public.list_post_likers(p_post_id uuid, p_lim integer DEFAULT 50)
 RETURNS TABLE(user_id uuid, full_name text, handle text, avatar_path text, created_at timestamp with time zone)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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
    and social.can_view_post(auth.uid(), p_post_id)
    and not social.hidden_user(auth.uid(), l.user_id)
  order by l.created_at desc
  limit p_lim;
$function$;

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
    p.country,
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
    and not social.hidden_user(auth.uid(), n.actor_id)
  order by n.created_at desc
  limit lim;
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
    p.country,
    coalesce(p.profile_visibility,'public') as profile_visibility,
    p.avatar_path
  from public.profiles p
  where p.user_id::text = any(p_ids)
    and auth.uid() is not null and not social.hidden_user(auth.uid(), p.user_id);
$function$;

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
  if social.hidden_user(me, p_uid) then
    return query select 0::bigint, 0::bigint, false;
    return;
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
    p.country,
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
    p.country,
    p.avatar_path,
    p.profile_visibility
  from public.profiles p
  where p.discovery_visibility = 'public'
    and p.user_id <> auth.uid()
    and social.can_suggest(auth.uid(), p.user_id)
  order by random()
  limit greatest(coalesce(lim, 30), 1)
$function$;

-- ===== Row rules: every old policy goes, because one that is too wide opens the table

do $$ declare p record; begin
  for p in select tablename, policyname from pg_policies where schemaname = 'public' and tablename in
    ('posts', 'post_workout_shares', 'post_comments', 'post_likes', 'post_comment_likes', 'profile_follows', 'notifications', 'notification_prefs')
  loop execute format('drop policy %I on public.%I', p.policyname, p.tablename); end loop;
end $$;

create policy posts_select on public.posts for select to authenticated
  using (social.can_view_post((select auth.uid()), author_id, visibility, hidden_at));
create policy posts_insert on public.posts for insert to authenticated with check (author_id = (select auth.uid()));
create policy posts_update on public.posts for update to authenticated
  using (author_id = (select auth.uid())) with check (author_id = (select auth.uid()));
create policy posts_delete on public.posts for delete to authenticated using (author_id = (select auth.uid()));

create policy shares_select on public.post_workout_shares for select to authenticated
  using (social.can_view_post((select auth.uid()), post_id));
create policy shares_write on public.post_workout_shares for all to authenticated
  using (exists (select 1 from public.posts p where p.id = post_id and p.author_id = (select auth.uid())))
  with check (exists (select 1 from public.posts p where p.id = post_id and p.author_id = (select auth.uid())));

create policy comments_select on public.post_comments for select to authenticated using (
  user_id = (select auth.uid()) or (hidden_at is null and social.can_view_post((select auth.uid()), post_id)
    and not social.hidden_user((select auth.uid()), user_id)));
create policy comments_insert on public.post_comments for insert to authenticated with check (
  user_id = (select auth.uid()) and social.can_comment((select auth.uid()), post_id, parent_comment_id, reply_to_comment_id));
create policy comments_update on public.post_comments for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy comments_delete on public.post_comments for delete to authenticated using (user_id = (select auth.uid())
  or exists (select 1 from public.posts p where p.id = post_id and p.author_id = (select auth.uid())));

create policy likes_select on public.post_likes for select to authenticated using (user_id = (select auth.uid())
  or (social.can_view_post((select auth.uid()), post_id) and not social.hidden_user((select auth.uid()), user_id)));
create policy likes_insert on public.post_likes for insert to authenticated
  with check (user_id = (select auth.uid()) and social.can_view_post((select auth.uid()), post_id));
create policy likes_delete on public.post_likes for delete to authenticated using (user_id = (select auth.uid()));

create policy comment_likes_select on public.post_comment_likes for select to authenticated using (user_id = (select auth.uid())
  or (social.can_view_comment((select auth.uid()), comment_id) and not social.hidden_user((select auth.uid()), user_id)));
create policy comment_likes_insert on public.post_comment_likes for insert to authenticated
  with check (user_id = (select auth.uid()) and social.can_view_comment((select auth.uid()), comment_id));
create policy comment_likes_delete on public.post_comment_likes for delete to authenticated using (user_id = (select auth.uid()));

create policy follows_select on public.profile_follows for select to authenticated
  using ((select auth.uid()) in (follower_id, following_id));
-- Approved at once only for a public account; for a private one it is a request.
create policy follows_insert on public.profile_follows for insert to authenticated with check (
  follower_id = (select auth.uid()) and (status = 'requested' or social.can_view_profile((select auth.uid()), following_id)));
create policy follows_update on public.profile_follows for update to authenticated
  using (following_id = (select auth.uid())) with check (following_id = (select auth.uid()));
create policy follows_delete on public.profile_follows for delete to authenticated
  using ((select auth.uid()) in (follower_id, following_id));

create policy notifications_select on public.notifications for select to authenticated
  using (user_id = (select auth.uid()) and not social.hidden_user((select auth.uid()), actor_id));
create policy notifications_update on public.notifications for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy prefs_select on public.notification_prefs for select to authenticated using (user_id = (select auth.uid()));
create policy prefs_insert on public.notification_prefs for insert to authenticated with check (user_id = (select auth.uid()));
create policy prefs_update on public.notification_prefs for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

revoke all on public.posts, public.post_workout_shares, public.post_comments, public.post_likes, public.post_comment_likes,
  public.profile_follows, public.notifications, public.notification_prefs, public.push_devices, public.push_tokens,
  public.post_comment_counts, public.public_profiles from anon;
-- Row rules do not cover truncate. Only social.is_moderator reads this table, for the caller.
revoke all on public.admins from public, anon, authenticated;
revoke truncate, references, trigger on public.posts, public.post_workout_shares, public.post_comments, public.post_likes,
  public.post_comment_likes, public.profile_follows, public.notifications, public.notification_prefs from authenticated;
revoke all on public.post_comment_counts, public.public_profiles from authenticated;
grant select on public.post_comment_counts, public.public_profiles to authenticated;
alter view public.post_comment_counts set (security_invoker = true);

-- Who blocked you, or whom you blocked, is not in the list of names either.
create or replace view public.public_profiles as
  select user_id,
    coalesce(nullif(trim(both from full_name), ''), 'User') as full_name,
    nullif(trim(both from avatar_path), '') as avatar_path,
    handle
  from public.profiles
  where not social.hidden_user((select auth.uid()), user_id);

-- ===== The functions of the new app. All answer for the signed-in user only.

create function social.me() returns uuid language plpgsql stable set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  return auth.uid();
end $$;

create function social.post_json(p_me uuid, p public.posts) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'author_id', p.author_id, 'type', p.type, 'text', p.text, 'visibility', p.visibility,
    'created_at', p.created_at, 'photo_path', p.photo_path, 'hidden', p.hidden_at is not null,
    'author_name', coalesce(nullif(trim(a.full_name), ''), 'User'), 'author_handle', a.handle,
    'author_avatar_path', nullif(trim(a.avatar_path), ''),
    'workout_id', w.workout_id, 'workout_title', w.workout_title, 'workout_snapshot', w.snapshot,
    'like_count', (select count(*) from public.post_likes l where l.post_id = p.id and not social.hidden_user(p_me, l.user_id)),
    'viewer_has_liked', exists (select 1 from public.post_likes l where l.post_id = p.id and l.user_id = p_me),
    'comments_count', (select count(*) from public.post_comments c where c.post_id = p.id and social.can_view_comment(p_me, c.id)))
  from (select 1) one
  left join public.profiles a on a.user_id = p.author_id
  left join public.post_workout_shares w on w.post_id = p.id;
$$;

-- Next page: the created_at and id of the last post, or for 'popular' the number already shown.
create function public.social_feed(p_mode text, p_before timestamptz default null, p_before_id uuid default null, p_offset integer default 0, p_lim integer default 20)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := social.me();
  lim integer := least(greatest(coalesce(p_lim, 20), 1), 50);
  result jsonb;
begin
  if p_mode in ('following', 'recent') then
    select jsonb_agg(social.post_json(me, x.p) order by (x.p).created_at desc, (x.p).id desc) into result from (
      select p from public.posts p
      where (p_before is null or (p.created_at, p.id) < (p_before, coalesce(p_before_id, '00000000-0000-0000-0000-000000000000')))
        and (p_mode = 'recent' or p.author_id = me or social.follows(me, p.author_id))
        and social.can_view_post(me, p.author_id, p.visibility, p.hidden_at) and not social.muted(me, p.author_id)
      order by p.created_at desc, p.id desc limit lim) x;
  elsif p_mode = 'popular' then
    select jsonb_agg(social.post_json(me, x.p) order by x.likes desc, (x.p).created_at desc, (x.p).id desc) into result from (
      select p, (select count(*) from public.post_likes l where l.post_id = p.id) as likes from public.posts p
      where p.created_at > now() - interval '7 days'
        and social.can_view_post(me, p.author_id, p.visibility, p.hidden_at) and not social.muted(me, p.author_id)
      order by likes desc, p.created_at desc, p.id desc limit lim offset greatest(coalesce(p_offset, 0), 0)) x;
  else
    raise exception 'Unknown feed: %', p_mode;
  end if;
  return coalesce(result, '[]');
end $$;

create function public.social_profile_posts(p_user_id uuid, p_before timestamptz default null, p_before_id uuid default null, p_lim integer default 20)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(social.post_json(social.me(), x.p) order by (x.p).created_at desc, (x.p).id desc), '[]') from (
    select p from public.posts p
    where p.author_id = p_user_id and social.can_view_post(social.me(), p.author_id, p.visibility, p.hidden_at)
      and (p_before is null or (p.created_at, p.id) < (p_before, coalesce(p_before_id, '00000000-0000-0000-0000-000000000000')))
    order by p.created_at desc, p.id desc limit least(greatest(coalesce(p_lim, 20), 1), 50)) x;
$$;

-- Null when the post is gone or not for this user; the app cannot tell which.
create function public.social_post(p_post_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select social.post_json(social.me(), p) from public.posts p
  where p.id = p_post_id and social.can_view_post(social.me(), p.author_id, p.visibility, p.hidden_at);
$$;

create function public.social_create_post(p_text text default null, p_visibility text default 'public', p_photo_path text default null, p_workout_id uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me uuid := social.me();
  clean text := nullif(trim(p_text), '');
  new_id uuid;
begin
  if p_visibility is null or p_visibility not in ('public', 'friends', 'private') then raise exception 'Invalid visibility'; end if;
  if char_length(clean) > 2000 then raise exception 'A post can have 2000 characters at most'; end if;
  if p_workout_id is null then
    if clean is null and p_photo_path is null then raise exception 'Write something or add a photo'; end if;
    insert into public.posts (author_id, type, text, visibility, photo_path) values (me, 'post', clean, p_visibility, p_photo_path) returning id into new_id;
  else
    if not exists (select 1 from public.sets s join public.workouts w on w.id = s.workout_id where w.id = p_workout_id and w.user_id = me) then
      raise exception 'This workout has no sets to share';
    end if;
    new_id := public.create_workout_share_post(p_workout_id, clean, p_visibility);
    update public.posts set photo_path = p_photo_path where id = new_id and p_photo_path is not null;
  end if;
  return public.social_post(new_id);
end $$;

create function public.social_comments(p_post_id uuid, p_after timestamptz default null, p_after_id uuid default null, p_lim integer default 100)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'post_id', c.post_id, 'user_id', c.user_id, 'parent_comment_id', c.parent_comment_id,
      'reply_to_comment_id', c.reply_to_comment_id, 'text', c.text, 'created_at', c.created_at, 'edited_at', c.edited_at,
      'hidden', c.hidden_at is not null,
      'author_name', coalesce(nullif(trim(a.full_name), ''), 'User'), 'author_handle', a.handle, 'author_avatar_path', nullif(trim(a.avatar_path), ''),
      'like_count', (select count(*) from public.post_comment_likes l where l.comment_id = c.id and not social.hidden_user(social.me(), l.user_id)),
      'viewer_has_liked', exists (select 1 from public.post_comment_likes l where l.comment_id = c.id and l.user_id = social.me())
    ) order by c.created_at, c.id), '[]')
  from (
    select * from public.post_comments c
    where c.post_id = p_post_id and social.can_view_post(social.me(), p_post_id) and social.can_view_comment(social.me(), c.id)
      and (c.parent_comment_id is null or social.can_view_comment(social.me(), c.parent_comment_id))
      and (p_after is null or (c.created_at, c.id) > (p_after, coalesce(p_after_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff')))
    order by c.created_at, c.id limit least(greatest(coalesce(p_lim, 100), 1), 300)) c
  left join public.profiles a on a.user_id = c.user_id;
$$;

create function social.person_json(p_me uuid, p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'user_id', p.user_id, 'full_name', coalesce(nullif(trim(p.full_name), ''), 'User'), 'handle', p.handle,
    'avatar_path', nullif(trim(p.avatar_path), ''), 'profile_visibility', p.profile_visibility,
    'follow_status', coalesce((select f.status::text from public.profile_follows f where f.follower_id = p_me and f.following_id = p.user_id), 'none'),
    'follows_me', coalesce((select f.status::text from public.profile_follows f where f.follower_id = p.user_id and f.following_id = p_me), 'none'),
    'is_friend', social.follows(p_me, p.user_id) and social.follows(p.user_id, p_me),
    'muted', social.muted(p_me, p.user_id),
    'blocked', exists (select 1 from social.blocks b where b.blocker_id = p_me and b.blocked_id = p.user_id))
  from public.profiles p where p.user_id = p_user;
$$;

-- One person, by id or by the handle of an invite link. Null when not found or when they blocked you.
-- Someone you blocked is still found by id, with nothing but the name, so you can undo it.
create function public.social_profile(p_user_id uuid default null, p_handle text default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select social.person_json(social.me(), p.user_id) || jsonb_build_object(
      'can_view', social.can_view_profile(social.me(), p.user_id),
      'followers_count', case when b.mine then 0 else (select count(*) from public.profile_follows f where f.following_id = p.user_id and f.status = 'accepted' and not social.hidden_user(social.me(), f.follower_id)) end,
      'following_count', case when b.mine then 0 else (select count(*) from public.profile_follows f where f.follower_id = p.user_id and f.status = 'accepted' and not social.hidden_user(social.me(), f.following_id)) end)
  from public.profiles p, lateral (select exists (select 1 from social.blocks where blocker_id = social.me() and blocked_id = p.user_id) as mine) b
  where (p.user_id = p_user_id or (p_user_id is null and lower(p.handle) = lower(ltrim(trim(p_handle), '@'))))
    and not exists (select 1 from social.blocks where blocker_id = p.user_id and blocked_id = social.me())
    and (p.user_id = social.me() or not social.suspended(p.user_id))
    and (p_user_id is not null or not b.mine);
$$;

create function public.social_people(p_kind text, p_query text default null, p_user_id uuid default null, p_offset integer default 0, p_lim integer default 30)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := social.me();
  whose uuid := coalesce(p_user_id, me);
  q text := replace(replace(replace(left(ltrim(trim(coalesce(p_query, '')), '@'), 50), '\', '\\'), '%', '\%'), '_', '\_');
  result jsonb;
begin
  if p_kind not in ('search', 'suggestions', 'friends', 'followers', 'following', 'incoming', 'outgoing', 'blocked', 'muted') or p_kind is null then
    raise exception 'Unknown list: %', p_kind;
  end if;
  if p_kind in ('friends', 'followers', 'following') and not social.can_view_profile(me, whose) then return '[]'; end if;
  with found as (
    select p.user_id, 0::bigint as rank, lower(coalesce(p.full_name, '')) as name, null::timestamptz as since
      from public.profiles p where p_kind = 'search' and q <> '' and p.user_id <> me and p.discovery_visibility = 'public'
        and (p.full_name ilike '%' || q || '%' or p.handle ilike '%' || q || '%') and p.handle not ilike q || '%'
    union all
    select p.user_id, 1, lower(coalesce(p.full_name, '')), null
      from public.profiles p where p_kind = 'search' and q <> '' and p.user_id <> me and p.discovery_visibility = 'public' and p.handle ilike q || '%'
    union all
    -- People your friends follow first, then who joined last.
    select p.user_id, (select count(*) from public.profile_follows a join public.profile_follows b on b.follower_id = a.following_id
        where a.follower_id = me and a.status = 'accepted' and b.following_id = p.user_id and b.status = 'accepted'), '', p.created_at
      from public.profiles p where p_kind = 'suggestions' and p.user_id <> me and social.can_suggest(me, p.user_id)
    union all
    select f.follower_id, 0, '', coalesce(f.accepted_at, f.created_at) from public.profile_follows f
      where f.following_id = whose and f.status = 'accepted'
        and (p_kind = 'followers' or (p_kind = 'friends' and social.follows(whose, f.follower_id)))
    union all
    select f.following_id, 0, '', coalesce(f.accepted_at, f.created_at) from public.profile_follows f
      where p_kind = 'following' and f.follower_id = whose and f.status = 'accepted'
    union all
    select f.follower_id, 0, '', f.created_at from public.profile_follows f where p_kind = 'incoming' and f.following_id = me and f.status = 'requested'
    union all
    select f.following_id, 0, '', f.created_at from public.profile_follows f where p_kind = 'outgoing' and f.follower_id = me and f.status = 'requested'
    union all
    select b.blocked_id, 0, '', b.created_at from social.blocks b where p_kind = 'blocked' and b.blocker_id = me
    union all
    select m.muted_id, 0, '', m.created_at from social.mutes m where p_kind = 'muted' and m.muter_id = me
  ), page as (
    select * from found where p_kind = 'blocked' or not social.hidden_user(me, user_id)
    order by rank desc, since desc nulls last, name, user_id
    limit least(greatest(coalesce(p_lim, 30), 1), 100) offset greatest(coalesce(p_offset, 0), 0)
  )
  select jsonb_agg(social.person_json(me, user_id) order by rank desc, since desc nulls last, name, user_id) into result from page;
  return coalesce(result, '[]');
end $$;

create function social.unread(p_user uuid) returns integer
language sql stable security definer set search_path = '' as $$
  select count(*)::integer from public.notifications
  where user_id = p_user and read_at is null and handled_at is null and not social.hidden_user(p_user, actor_id);
$$;

-- What the app needs when it opens: the numbers on the badges, and whether to show the reports.
create function public.social_status() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'unread', social.unread(social.me()),
    'requests', (select count(*) from public.profile_follows where following_id = social.me() and status = 'requested'),
    'moderator', social.is_moderator(social.me()),
    'open_reports', case when social.is_moderator(social.me()) then (select count(*) from social.reports where status = 'open') else 0 end);
$$;

create function public.social_notifications(p_before timestamptz default null, p_before_id uuid default null, p_lim integer default 40)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', n.id, 'actor_id', n.actor_id, 'type', n.type, 'post_id', n.post_id, 'comment_id', n.comment_id, 'payload', n.payload,
      'created_at', n.created_at, 'read_at', n.read_at, 'handled_at', n.handled_at, 'handled_action', n.handled_action,
      'actor_name', case when n.actor_id is not null then coalesce(nullif(trim(a.full_name), ''), 'User') end,
      'actor_handle', a.handle, 'actor_avatar_path', nullif(trim(a.avatar_path), '')
    ) order by n.created_at desc, n.id desc), '[]')
  from (
    select * from public.notifications n where n.user_id = social.me() and not social.hidden_user(social.me(), n.actor_id)
      and not (n.type = 'follow_request' and n.handled_at is not null)
      and (p_before is null or (n.created_at, n.id) < (p_before, coalesce(p_before_id, '00000000-0000-0000-0000-000000000000')))
    order by n.created_at desc, n.id desc limit least(greatest(coalesce(p_lim, 40), 1), 100)) n
  left join public.profiles a on a.user_id = n.actor_id;
$$;

-- Without ids: everything. Returns what is left unread, for the badge.
create function public.social_mark_read(p_ids uuid[] default null) returns integer
language plpgsql security definer set search_path = '' as $$
begin
  update public.notifications set read_at = now()
    where user_id = social.me() and read_at is null and (p_ids is null or id = any(p_ids));
  return social.unread(social.me());
end $$;

-- ===== Block, mute, report

create function public.social_block(p_user_id uuid, p_blocked boolean default true) returns void
language plpgsql security definer set search_path = '' as $$
declare me uuid := social.me();
begin
  if not p_blocked then
    delete from social.blocks where blocker_id = me and blocked_id = p_user_id;
    return;
  end if;
  insert into social.blocks (blocker_id, blocked_id) values (me, p_user_id) on conflict do nothing;
  -- Undoing the block does not bring these back.
  delete from public.profile_follows where (follower_id = me and following_id = p_user_id) or (follower_id = p_user_id and following_id = me);
  delete from public.notifications where (user_id = me and actor_id = p_user_id) or (user_id = p_user_id and actor_id = me);
end $$;

create function public.social_mute(p_user_id uuid, p_muted boolean default true) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_muted then insert into social.mutes (muter_id, muted_id) values (social.me(), p_user_id) on conflict do nothing;
  else delete from social.mutes where muter_id = social.me() and muted_id = p_user_id; end if;
end $$;

create function public.social_report(p_target_type text, p_target_id uuid, p_reason text, p_details text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := social.me();
  r social.reports;
  first_open boolean;
begin
  r.target_type := p_target_type;
  if p_target_type = 'post' and social.can_view_post(me, p_target_id) then
    select author_id, id, text into r.reported_id, r.post_id, r.reported_text from public.posts where id = p_target_id;
  elsif p_target_type = 'comment' and social.can_view_comment(me, p_target_id) then
    select user_id, post_id, id, text into r.reported_id, r.post_id, r.comment_id, r.reported_text from public.post_comments where id = p_target_id;
  elsif p_target_type = 'user' then
    select user_id, full_name into r.reported_id, r.reported_text from public.profiles where user_id = p_target_id;
  end if;
  if r.reported_id is null then raise exception 'This is no longer there'; end if;
  if r.reported_id = me then raise exception 'You cannot report yourself'; end if;
  if (select count(*) from social.reports where reporter_id = me and created_at > now() - interval '1 day') >= 50 then
    raise exception 'You have sent many reports today. Try again tomorrow';
  end if;
  first_open := not exists (select 1 from social.reports where target_type = p_target_type and target_id = p_target_id and status = 'open');
  insert into social.reports (reporter_id, reported_id, target_type, target_id, post_id, comment_id, reason, details, reported_text)
  values (me, r.reported_id, p_target_type, p_target_id, r.post_id, r.comment_id, p_reason, nullif(trim(p_details), ''), r.reported_text)
  on conflict do nothing;
  if first_open then
    insert into public.notifications (user_id, type, payload)
    select a.user_id, 'moderation_report', jsonb_build_object('message', 'New report to review') from public.admins a
    where exists (select 1 from auth.users u where u.id = a.user_id);
  end if;
end $$;

-- ===== For admins

create function social.require_moderator() returns uuid language plpgsql stable set search_path = '' as $$
begin
  if not social.is_moderator(social.me()) then raise exception 'Not allowed' using errcode = '42501'; end if;
  return social.me();
end $$;

-- One line per reported thing, with all reports about it together.
create function public.social_reports(p_open boolean default true, p_offset integer default 0, p_lim integer default 50) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  perform social.require_moderator();
  select jsonb_agg(x.line order by x.latest desc) into result from (
    select max(r.created_at) as latest, jsonb_build_object(
      'target_type', r.target_type, 'target_id', r.target_id, 'status', max(r.status), 'latest_at', max(r.created_at),
      'reports', count(*), 'reasons', jsonb_agg(distinct r.reason),
      'details', coalesce(jsonb_agg(r.details order by r.created_at desc) filter (where r.details is not null), '[]'),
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

-- 'hide' takes a post or comment away for everyone but its author; for a user it hides everything of
-- theirs and stops them from posting. 'dismiss' leaves it, and brings back what was hidden.
create function public.social_moderate(p_target_type text, p_target_id uuid, p_action text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := social.require_moderator();
  hide boolean := p_action = 'hide';
begin
  if p_action is null or p_action not in ('hide', 'dismiss') then raise exception 'Unknown action: %', p_action; end if;
  if not exists (select 1 from social.reports where target_type = p_target_type and target_id = p_target_id) then raise exception 'Nobody reported this'; end if;
  if p_target_type = 'post' then
    update public.posts set hidden_at = case when hide then coalesce(hidden_at, now()) end where id = p_target_id;
  elsif p_target_type = 'comment' then
    update public.post_comments set hidden_at = case when hide then coalesce(hidden_at, now()) end where id = p_target_id;
  elsif hide then
    if social.is_moderator(p_target_id) then raise exception 'An admin cannot be hidden'; end if;
    insert into social.suspensions (user_id) values (p_target_id) on conflict do nothing;
  else
    delete from social.suspensions where user_id = p_target_id;
  end if;
  update social.reports set status = case when hide then 'hidden' else 'dismissed' end, handled_at = now(), handled_by = me
    where target_type = p_target_type and target_id = p_target_id;
end $$;

-- ===== Push

-- A phone belongs to who signed in on it last.
create function public.social_register_push(p_token text, p_environment text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into social.push_tokens (token, user_id, environment) values (lower(p_token), social.me(), p_environment)
  on conflict (token) do update set user_id = excluded.user_id, environment = excluded.environment, updated_at = now();
  -- Ten phones per person is plenty; the oldest goes.
  delete from social.push_tokens where user_id = social.me() and token in (
    select token from social.push_tokens where user_id = social.me() order by updated_at desc, token offset 10);
end $$;

create function public.social_unregister_push(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from social.push_tokens where token = lower(p_token) and user_id = social.me();
$$;

create function social.wants_push(p_user uuid, p_type text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case
    when p_type = 'moderation_report' then true
    when p_type not in ('post_like', 'comment_like', 'post_comment', 'comment_reply', 'mention', 'follow_accepted', 'follow_request', 'follow_approved') then false
    else coalesce((select case p_type
        when 'post_like' then push_likes when 'comment_like' then push_likes
        when 'post_comment' then push_comments when 'comment_reply' then push_replies when 'mention' then push_mentions
        when 'follow_accepted' then push_new_followers else push_follow_requests end
      from public.notification_prefs where user_id = p_user), true) end;
$$;

-- For the server: what to send now. A claim that is not finished comes back after two minutes.
create function public.progressa_claim_pushes(p_limit integer default 50)
returns table(notification_id uuid, type text, actor_id uuid, actor_name text, post_id uuid, comment_id uuid, preview text, unread integer, devices jsonb)
language sql volatile security definer set search_path = '' as $$
  with chosen as (
    select n.id from public.notifications n
    where n.pushed_at is null and n.created_at > now() - interval '6 hours' and n.read_at is null and n.handled_at is null
      and n.push_attempts < 5 and (n.push_claimed_at is null or n.push_claimed_at < now() - interval '2 minutes')
      and exists (select 1 from social.push_tokens t where t.user_id = n.user_id)
      and social.wants_push(n.user_id, n.type)
      and not social.hidden_user(n.user_id, n.actor_id) and not social.muted(n.user_id, n.actor_id)
    order by n.created_at limit least(greatest(coalesce(p_limit, 50), 1), 200) for update of n skip locked
  ), claimed as (
    update public.notifications n set push_claimed_at = now(), push_attempts = n.push_attempts + 1
    from chosen where n.id = chosen.id returning n.*
  )
  select c.id, c.type, c.actor_id, nullif(trim(p.full_name), ''), c.post_id, c.comment_id, c.payload->>'text_preview', social.unread(c.user_id),
    (select jsonb_agg(jsonb_build_object('token', t.token, 'environment', t.environment)) from social.push_tokens t where t.user_id = c.user_id)
  from claimed c left join public.profiles p on p.user_id = c.actor_id;
$$;

create function public.progressa_finish_push(p_notification_id uuid, p_done boolean, p_dead_tokens text[] default '{}') returns void
language sql volatile security definer set search_path = '' as $$
  delete from social.push_tokens where token = any(p_dead_tokens);
  update public.notifications set pushed_at = now() where id = p_notification_id and p_done;
$$;

-- ===== Who may run what

-- Nobody without signing in runs a function with the rights of the owner. Who is signed in keeps
-- what they had, except for functions that only a trigger or the server needs.
do $$
declare f record; had boolean;
begin
  for f in select p.oid, p.oid::regprocedure as signature, p.prorettype = 'trigger'::regtype as is_trigger, p.proname
    from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef and p.prokind = 'f'
      and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
  loop
    had := has_function_privilege('authenticated', f.oid, 'execute') and not f.is_trigger
      and f.proname not in ('progressa_claim_pushes', 'progressa_finish_push', 'progressa_delete_user');
    execute format('revoke all on function %s from public, anon, authenticated', f.signature);
    if had then execute format('grant execute on function %s to authenticated', f.signature); end if;
    execute format('grant execute on function %s to service_role', f.signature);
    if has_function_privilege('anon', f.oid, 'execute') then
      raise exception 'progressa social: anon can still run %; apply this as the owner of that function', f.signature;
    end if;
  end loop;
end $$;

revoke all on all tables in schema social from public, anon, authenticated;
revoke all on all functions in schema social from public, anon, authenticated;
grant execute on all functions in schema social to service_role;
-- What the policies and the views ask, and the functions that run as the reader.
grant execute on function social.blocked(uuid, uuid), social.suspended(uuid), social.hidden_user(uuid, uuid), social.muted(uuid, uuid),
  social.can_view_profile(uuid, uuid), social.can_view_post(uuid, uuid), social.can_view_post(uuid, uuid, text, timestamptz),
  social.can_view_comment(uuid, uuid), social.can_comment(uuid, uuid, uuid, uuid), social.can_view_photo(uuid, text) to authenticated;

-- ===== Photos: storage belongs to another role

reset role;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('post-photos', 'post-photos', false, 10485760, array['image/jpeg']);

-- "avatars_select_public" let anyone read every file in every bucket.
do $$ declare p record; begin
  for p in select policyname from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'avatars\_%'
  loop execute format('drop policy %I on storage.objects', p.policyname); end loop;
end $$;
create policy avatars_select on storage.objects for select to authenticated using (bucket_id = 'avatars');
create policy avatars_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy avatars_update on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy avatars_delete on storage.objects for delete to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy post_photos_select on storage.objects for select to authenticated using (bucket_id = 'post-photos'
  and ((storage.foldername(name))[1] = (select auth.uid())::text or social.can_view_photo((select auth.uid()), name)));
create policy post_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'post-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy post_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'post-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- The API reads the new functions and columns.
notify pgrst, 'reload schema';
commit;
