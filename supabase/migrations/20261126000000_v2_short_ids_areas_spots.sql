-- MadManager schema v2
--   * Short, typeable, type-prefixed IDs (global, never reused):
--       B = business (org)   S = site   A = area   P = spot   I = item   M = movement (history)
--     e.g.  select * from stock where spot_id = 'P4';
--     Login user IDs (auth.users) stay Supabase UUIDs.
--   * Explicit hierarchy in three linked tables:  site → area → spot.
--       area  = aisle, room, walk-in, cage…   (container only)
--       spot  = shelf, rack, bin, pallet…     (stock lives ONLY here, enforced by FK)
--   * Each business names the levels itself: org.area_label / spot_label (+ plurals).
--   * Plain-text names beside every ID (full_path, item_name, spot_path, from/to_path),
--     kept current by triggers.
--
-- Converts existing v1 data in place: v1 top-level locations → areas, nested ones → spots
-- (deeper bins flattened into "Shelf 3 › Bin 1"), stock left loose in an area → an
-- "Unassigned" spot in that area. On a fresh database the v1 tables are empty.
--
-- Security model is unchanged: RLS per business, composite (org_id, id) foreign keys so
-- no row can reference another business's rows, stock/history writable only through
-- record_movement(), views use security_invoker.

-------------------------------------------------------------------------------
-- 0) snapshot v1 data (temp tables, dropped at the end of this file)
-------------------------------------------------------------------------------
create temp table v1_org as
  select id, name, created_at, row_number() over (order by created_at, id) as n from public.org;
create temp table v1_member as select * from public.member;
create temp table v1_site as
  select id, org_id, name, address, created_at, row_number() over (order by created_at, id) as n from public.site;
create temp table v1_area as
  select id, org_id, site_id, name, code, created_at, row_number() over (order by created_at, id) as n
    from public.location where parent_id is null;
create temp table v1_spot as
  with recursive up as (
    select l.id, l.id as top_id, l.parent_id from public.location l
    union all
    select up.id, p.id, p.parent_id from up join public.location p on p.id = up.parent_id
  )
  select l.id, l.org_id, u.top_id as area_id, l.code, l.created_at,
         -- path below the area: "Shelf 3", or "Shelf 3 › Bin 1" for deeper bins
         substr(lv.path, position(' › ' in lv.path) + 3) as name,
         row_number() over (order by l.created_at, l.id) as n
    from public.location l
    join up u on u.id = l.id and u.parent_id is null
    join public.location_view lv on lv.id = l.id
   where l.parent_id is not null;
-- areas holding loose stock get an "Unassigned" spot to receive it
create temp table v1_loose as
  select a.id as area_id, a.org_id, (select count(*) from v1_spot) + row_number() over (order by a.n) as n
    from v1_area a where exists (select 1 from public.stock s where s.location_id = a.id);
create temp table v1_item as
  select i.*, row_number() over (order by i.created_at, i.id) as n from public.item i;
create temp table v1_stock as select * from public.stock;
create temp table v1_movement as
  select m.*, row_number() over (order by m.id) as n from public.movement m;

-------------------------------------------------------------------------------
-- 1) drop v1 objects
-------------------------------------------------------------------------------
drop policy if exists photos_select on storage.objects;
drop policy if exists photos_insert on storage.objects;
drop policy if exists photos_update on storage.objects;
drop policy if exists photos_delete on storage.objects;

drop view if exists public.item_stock_summary, public.stock_view, public.movement_view, public.location_view;
drop table if exists public.movement, public.stock, public.item, public.location, public.site, public.member, public.org cascade;

drop function if exists
  public.record_movement(uuid, uuid, public.movement_kind, integer, uuid, uuid, text),
  public.create_org(text),
  public.add_member(uuid, text, public.member_role),
  public.remove_member(uuid, uuid),
  public.delete_org(uuid),
  public.purge_org(uuid),
  public.is_member(uuid),
  public.has_role(uuid, public.member_role[]),
  public.photo_org(text),
  public.location_no_cycle(),
  public.location_set_path(),
  public.location_propagate_path(),
  public.site_propagate_name(),
  public.item_propagate_name(),
  public.stock_set_names(),
  public.movement_set_names()
cascade;

-------------------------------------------------------------------------------
-- 2) ID sequences
-------------------------------------------------------------------------------
create sequence public.org_id_seq;
create sequence public.site_id_seq;
create sequence public.area_id_seq;
create sequence public.spot_id_seq;
create sequence public.item_id_seq;
create sequence public.movement_id_seq;

-------------------------------------------------------------------------------
-- 3) tables (columns ordered for reading in Studio: id, parent ids, names, data)
-------------------------------------------------------------------------------
create table public.org (
  id          text primary key default ('B' || nextval('public.org_id_seq')) check (id ~ '^B[0-9]+$'),
  name        text not null check (length(trim(name)) between 1 and 120),
  area_label  text not null default 'Area'  check (length(trim(area_label))  between 1 and 30),
  areas_label text not null default 'Areas' check (length(trim(areas_label)) between 1 and 30),
  spot_label  text not null default 'Spot'  check (length(trim(spot_label))  between 1 and 30),
  spots_label text not null default 'Spots' check (length(trim(spots_label)) between 1 and 30),
  created_at  timestamptz not null default now()
);
comment on table public.org is 'A customer business. area/spot labels = what this business calls its storage levels (e.g. Aisle/Shelf).';

create table public.member (
  org_id     text not null references public.org(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  email      text not null,
  role       public.member_role not null default 'staff',
  created_at timestamptz not null default now(),
  primary key (org_id, user_id)
);
create index member_user_idx on public.member (user_id);

create table public.site (
  id         text primary key default ('S' || nextval('public.site_id_seq')) check (id ~ '^S[0-9]+$'),
  org_id     text not null references public.org(id) on delete cascade,
  name       text not null check (length(trim(name)) between 1 and 120),
  address    text,
  created_at timestamptz not null default now(),
  unique (org_id, id)
);
comment on table public.site is 'A building or premises (Main Shop, Warehouse).';

create table public.area (
  id         text primary key default ('A' || nextval('public.area_id_seq')) check (id ~ '^A[0-9]+$'),
  org_id     text not null,
  site_id    text not null,
  full_path  text,   -- "Warehouse › Aisle B" (trigger)
  name       text not null check (length(trim(name)) between 1 and 120),
  code       text,   -- short label code, e.g. "B"
  created_at timestamptz not null default now(),
  unique (org_id, id),
  foreign key (org_id, site_id) references public.site (org_id, id) on delete cascade
);
create index area_site_idx on public.area (site_id);
comment on table public.area is 'A part of a site that holds spots: aisle, room, walk-in, cage. Holds no stock itself.';

create table public.spot (
  id         text primary key default ('P' || nextval('public.spot_id_seq')) check (id ~ '^P[0-9]+$'),
  org_id     text not null,
  area_id    text not null,
  full_path  text,   -- "Warehouse › Aisle B › Shelf 3" (trigger)
  name       text not null check (length(trim(name)) between 1 and 120),
  code       text,   -- short label code, e.g. "B-03"
  created_at timestamptz not null default now(),
  unique (org_id, id),
  foreign key (org_id, area_id) references public.area (org_id, id) on delete cascade
);
create index spot_area_idx on public.spot (area_id);
comment on table public.spot is 'Where stock actually sits: shelf, rack, bin, pallet. Every spot gets a QR label.';

create table public.item (
  id            text primary key default ('I' || nextval('public.item_id_seq')) check (id ~ '^I[0-9]+$'),
  org_id        text not null references public.org(id) on delete cascade,
  name          text not null check (length(trim(name)) between 1 and 200),
  sku           text,
  unit          text not null default 'ea',
  reorder_point integer check (reorder_point >= 0),
  description   text,
  photo_path    text,   -- storage path in bucket "photos": <org_id>/items/<file>
  archived      boolean not null default false,
  created_at    timestamptz not null default now(),
  unique (org_id, id),
  unique (org_id, sku)
);
create index item_org_name_idx on public.item (org_id, lower(name));

create table public.stock (
  org_id     text not null,
  item_id    text not null,
  spot_id    text not null,
  item_name  text,   -- trigger
  spot_path  text,   -- trigger
  qty        integer not null check (qty >= 0),
  updated_at timestamptz not null default now(),
  primary key (item_id, spot_id),
  -- RESTRICT: an item or spot that still holds stock can't be deleted; remove/move it first
  foreign key (org_id, item_id) references public.item (org_id, id) on delete restrict,
  foreign key (org_id, spot_id) references public.spot (org_id, id) on delete restrict
);
create index stock_spot_idx on public.stock (spot_id);
comment on table public.stock is 'How many of each item sit in each spot. Read-only to clients; changed only by record_movement().';

create table public.movement (
  id           text primary key default ('M' || nextval('public.movement_id_seq')) check (id ~ '^M[0-9]+$'),
  org_id       text not null references public.org(id) on delete cascade,
  kind         public.movement_kind not null,
  item_id      text,
  item_name    text,   -- trigger; kept if the item is later deleted
  qty          integer not null check (qty >= 0),   -- for 'adjust': the new counted quantity
  prev_qty     integer,                             -- for 'adjust': quantity before the count
  from_spot_id text,
  from_path    text,   -- trigger; kept if the spot is later deleted
  to_spot_id   text,
  to_path      text,
  note         text,
  actor_email  text,
  actor_id     uuid references auth.users(id) on delete set null,
  created_at   timestamptz not null default now(),
  -- history survives deletions: only the id column is nulled, the name/path text stays
  foreign key (org_id, item_id)      references public.item (org_id, id) on delete set null (item_id),
  foreign key (org_id, from_spot_id) references public.spot (org_id, id) on delete set null (from_spot_id),
  foreign key (org_id, to_spot_id)   references public.spot (org_id, id) on delete set null (to_spot_id)
);
create index movement_org_time_idx on public.movement (org_id, created_at desc);
create index movement_item_idx     on public.movement (item_id, created_at desc);
comment on table public.movement is 'Append-only history of every add/remove/move/count: who, what, when.';

-------------------------------------------------------------------------------
-- 4) readable-name triggers
-------------------------------------------------------------------------------
create function public.area_set_path() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select s.name || ' › ' || new.name into new.full_path from public.site s where s.id = new.site_id;
  return new;
end $$;
create trigger area_set_path before insert or update on public.area
  for each row execute function public.area_set_path();

create function public.spot_set_path() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select a.full_path || ' › ' || new.name into new.full_path from public.area a where a.id = new.area_id;
  return new;
end $$;
create trigger spot_set_path before insert or update on public.spot
  for each row execute function public.spot_set_path();

-- path changes cascade down: site → areas → spots → stock/history
create function public.site_propagate_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.area set full_path = null where site_id = new.id;   -- BEFORE trigger recomputes
  return null;
end $$;
create trigger site_propagate_name after update on public.site
  for each row when (old.name is distinct from new.name) execute function public.site_propagate_name();

create function public.area_propagate_path() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.spot set full_path = null where area_id = new.id;   -- BEFORE trigger recomputes
  return null;
end $$;
create trigger area_propagate_path after update on public.area
  for each row when (old.full_path is distinct from new.full_path) execute function public.area_propagate_path();

create function public.spot_propagate_path() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.stock    set spot_path = new.full_path where spot_id = new.id;
  update public.movement set from_path = new.full_path where from_spot_id = new.id;
  update public.movement set to_path   = new.full_path where to_spot_id = new.id;
  return null;
end $$;
create trigger spot_propagate_path after update on public.spot
  for each row when (old.full_path is distinct from new.full_path) execute function public.spot_propagate_path();

create function public.item_propagate_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.stock    set item_name = new.name where item_id = new.id;
  update public.movement set item_name = new.name where item_id = new.id;
  return null;
end $$;
create trigger item_propagate_name after update on public.item
  for each row when (old.name is distinct from new.name) execute function public.item_propagate_name();

create function public.stock_set_names() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select i.name into new.item_name from public.item i where i.id = new.item_id;
  select p.full_path into new.spot_path from public.spot p where p.id = new.spot_id;
  return new;
end $$;
create trigger stock_set_names before insert or update on public.stock
  for each row execute function public.stock_set_names();

-- history keeps any text it was given when the referenced row no longer exists
create function public.movement_set_names() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.item_id is not null then
    select i.name into new.item_name from public.item i where i.id = new.item_id;
  end if;
  if new.from_spot_id is not null then
    select p.full_path into new.from_path from public.spot p where p.id = new.from_spot_id;
  end if;
  if new.to_spot_id is not null then
    select p.full_path into new.to_path from public.spot p where p.id = new.to_spot_id;
  end if;
  return new;
end $$;
create trigger movement_set_names before insert on public.movement
  for each row execute function public.movement_set_names();

-------------------------------------------------------------------------------
-- 5) membership helpers + RLS
-------------------------------------------------------------------------------
create function public.is_member(p_org text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.member m where m.org_id = p_org and m.user_id = (select auth.uid()));
$$;

create function public.has_role(p_org text, p_roles public.member_role[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.member m
                  where m.org_id = p_org and m.user_id = (select auth.uid()) and m.role = any (p_roles));
$$;

alter table public.org      enable row level security;
alter table public.member   enable row level security;
alter table public.site     enable row level security;
alter table public.area     enable row level security;
alter table public.spot     enable row level security;
alter table public.item     enable row level security;
alter table public.stock    enable row level security;
alter table public.movement enable row level security;

create policy org_select on public.org for select to authenticated using (public.is_member(id));
create policy org_update on public.org for update to authenticated
  using (public.has_role(id, '{owner,admin}')) with check (public.has_role(id, '{owner,admin}'));

create policy member_select on public.member for select to authenticated using (public.is_member(org_id));

-- site / area / spot / item: members read, create, edit; owners/admins delete
do $$
declare t text;
begin
  foreach t in array array['site', 'area', 'spot', 'item'] loop
    execute format('create policy %1$s_select on public.%1$s for select to authenticated using (public.is_member(org_id))', t);
    execute format('create policy %1$s_insert on public.%1$s for insert to authenticated with check (public.is_member(org_id))', t);
    execute format('create policy %1$s_update on public.%1$s for update to authenticated using (public.is_member(org_id)) with check (public.is_member(org_id))', t);
    execute format('create policy %1$s_delete on public.%1$s for delete to authenticated using (public.has_role(org_id, ''{owner,admin}''))', t);
  end loop;
end $$;

-- stock / history: read-only to clients
create policy stock_select    on public.stock    for select to authenticated using (public.is_member(org_id));
create policy movement_select on public.movement for select to authenticated using (public.is_member(org_id));

-------------------------------------------------------------------------------
-- 6) RPCs
-------------------------------------------------------------------------------
create function public.create_org(p_name text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
  v_org   text;
begin
  if v_uid is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select u.email into v_email from auth.users u where u.id = v_uid;
  insert into public.org (name) values (trim(p_name)) returning id into v_org;
  insert into public.member (org_id, user_id, email, role) values (v_org, v_uid, coalesce(v_email, ''), 'owner');
  return v_org;
end $$;

create function public.add_member(p_org text, p_email text, p_role public.member_role default 'staff') returns void
language plpgsql security definer set search_path = '' as $$
declare v_user uuid; v_email text;
begin
  if not public.has_role(p_org, '{owner,admin}') then
    raise exception 'only owners and admins can add members' using errcode = '42501';
  end if;
  if p_role = 'owner' and not public.has_role(p_org, '{owner}') then
    raise exception 'only owners can make someone an owner' using errcode = '42501';
  end if;
  select u.id, u.email into v_user, v_email from auth.users u where lower(u.email) = lower(trim(p_email));
  if v_user is null then
    raise exception 'no MadManager account for %. Ask them to sign up first, then add them.', p_email;
  end if;
  insert into public.member (org_id, user_id, email, role) values (p_org, v_user, v_email, p_role)
  on conflict (org_id, user_id) do update set role = excluded.role;
end $$;

create function public.remove_member(p_org text, p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_is_owner boolean;
begin
  if not public.has_role(p_org, '{owner,admin}') then
    raise exception 'only owners and admins can remove members' using errcode = '42501';
  end if;
  v_is_owner := exists (select 1 from public.member where org_id = p_org and user_id = p_user and role = 'owner');
  if v_is_owner and (select count(*) from public.member where org_id = p_org and role = 'owner') = 1 then
    raise exception 'cannot remove the last owner';
  end if;
  if v_is_owner and not public.has_role(p_org, '{owner}') then
    raise exception 'only owners can remove an owner' using errcode = '42501';
  end if;
  delete from public.member where org_id = p_org and user_id = p_user;
end $$;

-- The ONLY way stock changes: stock update + history row in one transaction.
--   receive: +qty into p_to          remove: -qty from p_from
--   move:    p_from → p_to           adjust: set count at p_to (records prev_qty)
-- p_from / p_to are SPOT ids (P…); an area can't hold stock.
create function public.record_movement(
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
  if not public.is_member(p_org) then
    raise exception 'not a member of this business' using errcode = '42501';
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

-- delete a whole business; stock and history first (RESTRICT FKs), then the rest cascades
create function public.purge_org(p_org text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.stock    where org_id = p_org;
  delete from public.movement where org_id = p_org;
  delete from public.org      where id = p_org;   -- cascades member, site → area → spot, item
end $$;

create function public.delete_org(p_org text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_role(p_org, '{owner}') then
    raise exception 'only an owner can delete the business' using errcode = '42501';
  end if;
  perform public.purge_org(p_org);
end $$;

-------------------------------------------------------------------------------
-- 7) read views for the app (security_invoker → caller's RLS applies)
-------------------------------------------------------------------------------
-- areas and spots in one list; spots have parent_id = their area
create view public.location_view with (security_invoker = true) as
select a.id, a.org_id, a.site_id, null::text as parent_id, a.name, a.code,
       a.name as path, 0 as depth, s.name as site_name, a.full_path, a.created_at
  from public.area a join public.site s on s.id = a.site_id
union all
select p.id, p.org_id, a.site_id, p.area_id, p.name, p.code,
       a.name || ' › ' || p.name, 1, s.name, p.full_path, p.created_at
  from public.spot p join public.area a on a.id = p.area_id join public.site s on s.id = a.site_id;

create view public.stock_view with (security_invoker = true) as
select s.org_id, s.item_id, s.item_name, i.sku, i.unit, i.photo_path, i.reorder_point,
       s.spot_id as location_id, p.code as location_code, a.site_id, st.name as site_name,
       s.spot_path as location_path, s.qty, s.updated_at
  from public.stock s
  join public.item i  on i.id = s.item_id
  join public.spot p  on p.id = s.spot_id
  join public.area a  on a.id = p.area_id
  join public.site st on st.id = a.site_id;

create view public.movement_view with (security_invoker = true) as
select m.id, m.org_id, m.item_id, m.item_name, coalesce(i.unit, '') as unit, m.kind, m.qty, m.prev_qty, m.note,
       m.from_spot_id as from_location_id, m.from_path,
       m.to_spot_id   as to_location_id,   m.to_path,
       m.actor_email, m.created_at
  from public.movement m left join public.item i on i.id = m.item_id;

create view public.item_stock_summary with (security_invoker = true) as
select i.id as item_id, i.org_id, i.name, i.sku, i.unit, i.reorder_point, i.archived,
       coalesce(sum(s.qty), 0)::int as total_qty,
       count(s.spot_id)::int        as location_count,
       coalesce(jsonb_agg(jsonb_build_object('location_id', s.spot_id, 'path', s.spot_path, 'code', p.code, 'qty', s.qty)
                          order by s.spot_path) filter (where s.spot_id is not null), '[]'::jsonb) as locations
  from public.item i
  left join public.stock s on s.item_id = i.id
  left join public.spot p  on p.id = s.spot_id
 group by i.id;

-------------------------------------------------------------------------------
-- 8) photos bucket policies (objects stored under "<org_id>/…", e.g. "B1/items/…")
-------------------------------------------------------------------------------
create function public.photo_org(p_name text) returns text
language sql immutable set search_path = '' as $$
  select case when split_part(p_name, '/', 1) ~ '^B[0-9]+$' then split_part(p_name, '/', 1) end;
$$;

create policy photos_select on storage.objects for select to authenticated
  using (bucket_id = 'photos' and public.is_member(public.photo_org(name)));
create policy photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'photos' and public.is_member(public.photo_org(name)));
create policy photos_update on storage.objects for update to authenticated
  using (bucket_id = 'photos' and public.is_member(public.photo_org(name)));
create policy photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'photos' and public.has_role(public.photo_org(name), '{owner,admin}'));

-------------------------------------------------------------------------------
-- 9) privileges + realtime
-------------------------------------------------------------------------------
revoke all on all tables    in schema public from anon;
revoke all on all sequences in schema public from anon;
grant usage on all sequences in schema public to authenticated;

-- Supabase's default privileges grant EXECUTE on every new function to anon AND authenticated,
-- so revoke from all three, then grant back only what clients may call.
revoke execute on all functions in schema public from anon, authenticated, public;
grant execute on function
  public.is_member(text), public.has_role(text, public.member_role[]), public.photo_org(text),
  public.create_org(text), public.add_member(text, text, public.member_role), public.remove_member(text, uuid),
  public.record_movement(text, text, public.movement_kind, integer, text, text, text), public.delete_org(text)
to authenticated;
-- purge_org and the trigger functions stay callable only by the database owner

alter publication supabase_realtime add table
  public.site, public.area, public.spot, public.item, public.stock, public.movement;

-------------------------------------------------------------------------------
-- 10) load v1 data under the new IDs
-------------------------------------------------------------------------------
create temp table map as
  select 'org'  as kind, id as old, 'B' || n as new from v1_org
  union all select 'site', id, 'S' || n from v1_site
  union all select 'area', id, 'A' || n from v1_area
  union all select 'spot', id, 'P' || n from v1_spot
  union all select 'loose', area_id, 'P' || n from v1_loose
  union all select 'item', id, 'I' || n from v1_item;

create function pg_temp.m(p_kind text, p_old uuid) returns text language sql stable as $$
  select new from map where kind = p_kind and old = p_old;
$$;

-- migrated businesses keep the Aisle/Shelf wording they were set up with
insert into public.org (id, name, area_label, areas_label, spot_label, spots_label, created_at)
  select pg_temp.m('org', id), name, 'Aisle', 'Aisles', 'Shelf', 'Shelves', created_at from v1_org;
insert into public.member (org_id, user_id, email, role, created_at)
  select pg_temp.m('org', org_id), user_id, email, role, created_at from v1_member;
insert into public.site (id, org_id, name, address, created_at)
  select pg_temp.m('site', id), pg_temp.m('org', org_id), name, address, created_at from v1_site;
insert into public.area (id, org_id, site_id, name, code, created_at)
  select pg_temp.m('area', id), pg_temp.m('org', org_id), pg_temp.m('site', site_id), name, code, created_at from v1_area;
insert into public.spot (id, org_id, area_id, name, code, created_at)
  select pg_temp.m('spot', id), pg_temp.m('org', org_id), pg_temp.m('area', area_id), name, code, created_at from v1_spot
  union all
  select pg_temp.m('loose', area_id), pg_temp.m('org', org_id), pg_temp.m('area', area_id), 'Unassigned', null, now() from v1_loose;
insert into public.item (id, org_id, name, sku, unit, reorder_point, description, photo_path, archived, created_at)
  select pg_temp.m('item', id), pg_temp.m('org', org_id), name, sku, unit, reorder_point, description,
         null,  -- v1 photo paths used UUID folders; none survive the rename
         archived, created_at from v1_item;
insert into public.stock (org_id, item_id, spot_id, qty, updated_at)
  select pg_temp.m('org', org_id), pg_temp.m('item', item_id),
         coalesce(pg_temp.m('spot', location_id), pg_temp.m('loose', location_id)), qty, updated_at
    from v1_stock;
-- history: area-level references (v1 loose stock) keep their path text with no spot id
insert into public.movement (id, org_id, kind, item_id, item_name, qty, prev_qty,
                             from_spot_id, from_path, to_spot_id, to_path, note, actor_email, actor_id, created_at)
  select 'M' || n, pg_temp.m('org', org_id), kind, pg_temp.m('item', item_id), item_name, qty, prev_qty,
         pg_temp.m('spot', from_location_id), from_path, pg_temp.m('spot', to_location_id), to_path,
         note, actor_email, actor_id, created_at
    from v1_movement;

select setval('public.org_id_seq',      coalesce((select max(n) from v1_org), 0) + 1, false);
select setval('public.site_id_seq',     coalesce((select max(n) from v1_site), 0) + 1, false);
select setval('public.area_id_seq',     coalesce((select max(n) from v1_area), 0) + 1, false);
select setval('public.spot_id_seq',     (select count(*) from v1_spot) + (select count(*) from v1_loose) + 1, false);
select setval('public.item_id_seq',     coalesce((select max(n) from v1_item), 0) + 1, false);
select setval('public.movement_id_seq', coalesce((select max(n) from v1_movement), 0) + 1, false);

drop function pg_temp.m(text, uuid);
drop table map, v1_org, v1_member, v1_site, v1_area, v1_spot, v1_loose, v1_item, v1_stock, v1_movement;
