-- Roles v2: Admin / Manager / User / Viewer per business, plus vendor-controlled business creation.
--
--   Existing members convert in place:  owner → admin,  admin → manager,  staff → user.
--
--   | action                                   | admin | manager | user          | viewer |
--   |------------------------------------------|-------|---------|---------------|--------|
--   | see inventory, history, labels            |  yes  |  yes    |  yes          |  yes   |
--   | record add / remove / move                |  yes  |  yes    |  yes          |  no    |
--   | count correction (adjust)                 |  yes  |  yes    |  note needed  |  no    |
--   | create / edit items, item photos          |  yes  |  yes    |  yes          |  no    |
--   | delete or archive items                   |  yes  |  yes    |  no           |  no    |
--   | create / rename / delete site, area, spot |  yes  |  yes    |  no           |  no    |
--   | storage names, business name              |  yes  |  yes    |  no           |  no    |
--   | add / remove users and viewers            |  yes  |  yes    |  no           |  no    |
--   | add / remove / change managers & admins   |  yes  |  no     |  no           |  no    |
--   | delete the business                       |  yes  |  no     |  no           |  no    |
--   | edit or delete history                    |  no   |  no     |  no           |  no    |
--
--   Creating a business is NOT a per-business permission: only platform admins (the vendor)
--   can, via create_org(name, admin_email). Add a platform admin as the DB owner:
--     insert into public.platform_admin (user_id, note)
--       select id, 'vendor' from auth.users where email = 'you@example.com';

-------------------------------------------------------------------------------
-- 1) roles
-------------------------------------------------------------------------------
alter type public.member_role rename value 'admin' to 'manager';
alter type public.member_role rename value 'owner' to 'admin';
alter type public.member_role rename value 'staff' to 'user';
alter type public.member_role add value if not exists 'viewer';
alter table public.member alter column role set default 'user';

-------------------------------------------------------------------------------
-- 2) platform admins (vendor)
-------------------------------------------------------------------------------
create table public.platform_admin (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  note       text,
  created_at timestamptz not null default now()
);
comment on table public.platform_admin is 'MadManager vendor accounts: may create businesses. Rows are added by the DB owner only.';
alter table public.platform_admin enable row level security;
create policy platform_admin_self on public.platform_admin for select to authenticated
  using (user_id = (select auth.uid()));

create function public.is_platform_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.platform_admin where user_id = (select auth.uid()));
$$;

-------------------------------------------------------------------------------
-- 3) permission helpers (one place that defines what each role may do)
-------------------------------------------------------------------------------
create function public.can_write(p_org text) returns boolean      -- record stock, create/edit items
language sql stable security definer set search_path = '' as $$
  select public.has_role(p_org, '{admin,manager,user}');
$$;
create function public.can_manage(p_org text) returns boolean     -- structure, deletes, users/viewers, labels
language sql stable security definer set search_path = '' as $$
  select public.has_role(p_org, '{admin,manager}');
$$;
create function public.is_org_admin(p_org text) returns boolean   -- managers/admins, delete business
language sql stable security definer set search_path = '' as $$
  select public.has_role(p_org, '{admin}');
$$;

-------------------------------------------------------------------------------
-- 4) row-level security, rewritten per role
-------------------------------------------------------------------------------
drop policy if exists org_update on public.org;
create policy org_update on public.org for update to authenticated
  using (public.can_manage(id)) with check (public.can_manage(id));

do $$
declare t text;
begin
  -- structure: managers and admins only
  foreach t in array array['site', 'area', 'spot'] loop
    execute format('drop policy if exists %1$s_insert on public.%1$s', t);
    execute format('drop policy if exists %1$s_update on public.%1$s', t);
    execute format('drop policy if exists %1$s_delete on public.%1$s', t);
    execute format('create policy %1$s_insert on public.%1$s for insert to authenticated with check (public.can_manage(org_id))', t);
    execute format('create policy %1$s_update on public.%1$s for update to authenticated using (public.can_manage(org_id)) with check (public.can_manage(org_id))', t);
    execute format('create policy %1$s_delete on public.%1$s for delete to authenticated using (public.can_manage(org_id))', t);
  end loop;
end $$;

-- items: users create/edit, managers+ delete
drop policy if exists item_insert on public.item;
drop policy if exists item_update on public.item;
drop policy if exists item_delete on public.item;
create policy item_insert on public.item for insert to authenticated with check (public.can_write(org_id));
create policy item_update on public.item for update to authenticated
  using (public.can_write(org_id)) with check (public.can_write(org_id));
create policy item_delete on public.item for delete to authenticated using (public.can_manage(org_id));

-- archiving hides an item like a delete, so it needs manager+ too
create function public.item_guard_archive() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.archived is distinct from old.archived and auth.uid() is not null
     and not public.can_manage(new.org_id) then
    raise exception 'only managers and admins can archive items' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger item_guard_archive before update on public.item
  for each row execute function public.item_guard_archive();

-- photos
drop policy if exists photos_insert on storage.objects;
drop policy if exists photos_update on storage.objects;
drop policy if exists photos_delete on storage.objects;
create policy photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'photos' and public.can_write(public.photo_org(name)));
create policy photos_update on storage.objects for update to authenticated
  using (bucket_id = 'photos' and public.can_write(public.photo_org(name)));
create policy photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'photos' and public.can_manage(public.photo_org(name)));

-------------------------------------------------------------------------------
-- 5) RPCs, rewritten per role
-------------------------------------------------------------------------------
drop function if exists public.create_org(text);
create function public.create_org(p_name text, p_admin_email text default null) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_user  uuid;
  v_email text;
  v_org   text;
begin
  if not public.is_platform_admin() then
    raise exception 'only the MadManager vendor can create businesses' using errcode = '42501';
  end if;
  if nullif(trim(p_admin_email), '') is null then
    select u.id, u.email into v_user, v_email from auth.users u where u.id = auth.uid();
  else
    select u.id, u.email into v_user, v_email from auth.users u where lower(u.email) = lower(trim(p_admin_email));
    if v_user is null then
      raise exception 'no MadManager account for %. Ask them to sign up first.', p_admin_email;
    end if;
  end if;
  insert into public.org (name) values (trim(p_name)) returning id into v_org;
  insert into public.member (org_id, user_id, email, role) values (v_org, v_user, coalesce(v_email, ''), 'admin');
  return v_org;
end $$;

create or replace function public.add_member(p_org text, p_email text, p_role public.member_role default 'user') returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_user     uuid;
  v_email    text;
  v_existing public.member_role;
begin
  if not public.can_manage(p_org) then
    raise exception 'only managers and admins can add people' using errcode = '42501';
  end if;
  if p_role in ('admin', 'manager') and not public.is_org_admin(p_org) then
    raise exception 'only admins can make someone a manager or admin' using errcode = '42501';
  end if;
  select u.id, u.email into v_user, v_email from auth.users u where lower(u.email) = lower(trim(p_email));
  if v_user is null then
    raise exception 'no MadManager account for %. Ask them to sign up first, then add them.', p_email;
  end if;
  select role into v_existing from public.member where org_id = p_org and user_id = v_user;
  if v_existing in ('admin', 'manager') and not public.is_org_admin(p_org) then
    raise exception 'only admins can change a manager''s or admin''s role' using errcode = '42501';
  end if;
  if v_existing = 'admin' and p_role <> 'admin'
     and (select count(*) from public.member where org_id = p_org and role = 'admin') = 1 then
    raise exception 'cannot demote the last admin';
  end if;
  insert into public.member (org_id, user_id, email, role) values (p_org, v_user, v_email, p_role)
  on conflict (org_id, user_id) do update set role = excluded.role;
end $$;

create or replace function public.remove_member(p_org text, p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_role public.member_role;
begin
  if not public.can_manage(p_org) then
    raise exception 'only managers and admins can remove people' using errcode = '42501';
  end if;
  select role into v_role from public.member where org_id = p_org and user_id = p_user;
  if v_role is null then return; end if;
  if v_role in ('admin', 'manager') and not public.is_org_admin(p_org) then
    raise exception 'only admins can remove a manager or admin' using errcode = '42501';
  end if;
  if v_role = 'admin' and (select count(*) from public.member where org_id = p_org and role = 'admin') = 1 then
    raise exception 'cannot remove the last admin';
  end if;
  delete from public.member where org_id = p_org and user_id = p_user;
end $$;

create or replace function public.delete_org(p_org text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not (public.is_org_admin(p_org) or public.is_platform_admin()) then
    raise exception 'only an admin can delete the business' using errcode = '42501';
  end if;
  perform public.purge_org(p_org);
end $$;

-- same as v2, plus: viewers can't record; users must give a note for count corrections
create or replace function public.record_movement(
  p_org  text,
  p_item text,
  p_kind public.movement_kind,
  p_qty  integer,
  p_from text default null,
  p_to   text default null,
  p_note text default null
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
  v_prev  integer;
  v_id    text;
begin
  if not public.can_write(p_org) then
    raise exception 'your role can''t record stock changes in this business' using errcode = '42501';
  end if;
  if p_kind = 'adjust' and not public.can_manage(p_org) and nullif(trim(p_note), '') is null then
    raise exception 'a count correction needs a note saying why';
  end if;
  if p_qty is null or p_qty < 0 then raise exception 'quantity must be zero or more'; end if;
  if p_kind <> 'adjust' and p_qty = 0 then raise exception 'quantity must be more than zero'; end if;

  if p_kind = 'receive' and (p_to is null or p_from is not null) then raise exception 'receive needs a destination only'; end if;
  if p_kind = 'remove'  and (p_from is null or p_to is not null) then raise exception 'remove needs a source only'; end if;
  if p_kind = 'move'    and (p_from is null or p_to is null or p_from = p_to) then raise exception 'move needs two different spots'; end if;
  if p_kind = 'adjust'  and (p_to is null or p_from is not null) then raise exception 'adjust needs the counted spot only'; end if;

  if not exists (select 1 from public.item where id = p_item and org_id = p_org) then
    raise exception 'item not found';
  end if;
  if p_from is not null and not exists (select 1 from public.spot where id = p_from and org_id = p_org) then
    raise exception 'source spot not found (stock lives in spots, not areas)';
  end if;
  if p_to is not null and not exists (select 1 from public.spot where id = p_to and org_id = p_org) then
    raise exception 'destination spot not found (stock lives in spots, not areas)';
  end if;

  if p_kind in ('remove', 'move') then
    update public.stock set qty = qty - p_qty, updated_at = now()
     where item_id = p_item and spot_id = p_from and qty >= p_qty;
    if not found then raise exception 'not enough stock at the source spot'; end if;
    delete from public.stock where item_id = p_item and spot_id = p_from and qty = 0;
  end if;

  if p_kind in ('receive', 'move') then
    insert into public.stock (org_id, item_id, spot_id, qty) values (p_org, p_item, p_to, p_qty)
    on conflict (item_id, spot_id) do update set qty = public.stock.qty + excluded.qty, updated_at = now();
  end if;

  if p_kind = 'adjust' then
    select qty into v_prev from public.stock where item_id = p_item and spot_id = p_to for update;
    v_prev := coalesce(v_prev, 0);
    if p_qty = 0 then
      delete from public.stock where item_id = p_item and spot_id = p_to;
    else
      insert into public.stock (org_id, item_id, spot_id, qty) values (p_org, p_item, p_to, p_qty)
      on conflict (item_id, spot_id) do update set qty = excluded.qty, updated_at = now();
    end if;
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  insert into public.movement (org_id, kind, item_id, qty, prev_qty, from_spot_id, to_spot_id, note, actor_id, actor_email)
  values (p_org, p_kind, p_item, p_qty, v_prev, p_from, p_to, nullif(trim(p_note), ''), v_uid, v_email)
  returning id into v_id;
  return v_id;
end $$;

-------------------------------------------------------------------------------
-- 6) privileges: Supabase grants EXECUTE on new functions to anon AND authenticated by
--    default, so revoke everything and grant back only what clients may call.
-------------------------------------------------------------------------------
revoke all on public.platform_admin from anon;
revoke execute on all functions in schema public from anon, authenticated, public;
grant execute on function
  public.is_member(text), public.has_role(text, public.member_role[]), public.photo_org(text),
  public.can_write(text), public.can_manage(text), public.is_org_admin(text), public.is_platform_admin(),
  public.create_org(text, text), public.add_member(text, text, public.member_role), public.remove_member(text, uuid),
  public.record_movement(text, text, public.movement_kind, integer, text, text, text), public.delete_org(text)
to authenticated;
