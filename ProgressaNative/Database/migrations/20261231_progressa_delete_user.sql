begin;
-- Deletes one user and everything that is theirs, for "Delete account" in Progressa. Called only by
-- the Quantivita server with the service role, after it has verified who is asking.
--
-- All or nothing: if a row cannot be deleted, the whole call fails and nothing is gone. The tables
-- are looked up, so a new table is covered as long as it refers to auth.users or has a user_id.
create function public.progressa_delete_user(p_user_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t record;
  removed bigint;
  progress boolean;
  blocked text;
begin
  perform 1 from auth.users where id = p_user_id for update;
  if not found then return; end if; -- deleted before: asking twice is fine

  -- Tables can refer to each other without "on delete cascade", so go round until all are empty.
  loop
    progress := false;
    blocked := null;
    for t in
      select c.relname::text as table_name, a.attname::text as column_name
      from pg_catalog.pg_constraint k
      join pg_catalog.pg_class c on c.oid = k.conrelid
      join pg_catalog.pg_namespace n on n.oid = c.relnamespace
      join pg_catalog.pg_attribute a on a.attrelid = c.oid and a.attnum = k.conkey[1]
      where k.contype = 'f' and k.confrelid = 'auth.users'::regclass and n.nspname = 'public'
        and pg_catalog.cardinality(k.conkey) = 1 and k.confdeltype not in ('n', 'd')
      union
      select c.relname::text, a.attname::text
      from pg_catalog.pg_class c
      join pg_catalog.pg_namespace n on n.oid = c.relnamespace
      join pg_catalog.pg_attribute a on a.attrelid = c.oid
      where n.nspname = 'public' and c.relkind in ('r', 'p') and a.attname = 'user_id'
        and a.atttypid = 'pg_catalog.uuid'::pg_catalog.regtype and not a.attisdropped
    loop
      begin
        execute format('delete from public.%I where %I = $1', t.table_name, t.column_name) using p_user_id;
        get diagnostics removed = row_count;
        progress := progress or removed > 0;
      exception when foreign_key_violation then
        blocked := t.table_name;
      end;
    end loop;
    exit when blocked is null;
    if not progress then
      raise exception 'progressa delete: % still has rows that other data refers to', blocked using errcode = '23503';
    end if;
  end loop;

  delete from auth.users where id = p_user_id;
end $$;

revoke all on function public.progressa_delete_user(uuid) from public;
-- Supabase grants every new public function to these roles by default.
do $$ declare r text; begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on function public.progressa_delete_user(uuid) from %I', r);
    end if;
  end loop;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.progressa_delete_user(uuid) to service_role;
  end if;
end $$;
commit;
