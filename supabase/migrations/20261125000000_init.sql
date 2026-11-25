-- MadManager — initial schema
-- Multi-tenant inventory: org → site → location (nested bins) ; item ; stock ; movement (audit log)
--
-- Security model (read this before changing anything):
--   * Every tenant table carries org_id and has RLS: you see/write only orgs you are a member of.
--   * Cross-tenant references are impossible at the schema level: child rows reference parents via
--     COMPOSITE foreign keys (org_id, id), so a location in org A can never point at a site in org B,
--     even through a security-definer function.
--   * stock and movement have NO write policies. The only way to change stock is the
--     record_movement() RPC, which updates stock and appends the audit row in one transaction.
--   * Views use security_invoker so they respect the caller's RLS (a plain view would bypass it).

-------------------------------------------------------------------------------
-- Types
-------------------------------------------------------------------------------
create type public.member_role   as enum ('owner', 'admin', 'staff');
create type public.movement_kind as enum ('receive', 'remove', 'move', 'adjust');

-------------------------------------------------------------------------------
-- Tables
-------------------------------------------------------------------------------
create table public.org (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (length(trim(name)) between 1 and 120),
  created_at timestamptz not null default now()
);

create table public.member (
  org_id     uuid not null references public.org(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  email      text not null,               -- denormalized so members can see each other (auth.users is private)
  role       public.member_role not null default 'staff',
  created_at timestamptz not null default now(),
  primary key (org_id, user_id)
);
create index member_user_idx on public.member (user_id);

create table public.site (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null references public.org(id) on delete cascade,
  name       text not null check (length(trim(name)) between 1 and 120),
  address    text,
  created_at timestamptz not null default now(),
  unique (org_id, id)
);

create table public.location (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null,
  site_id    uuid not null,
  parent_id  uuid,                         -- null = top level within the site (e.g. "Aisle B")
  name       text not null check (length(trim(name)) between 1 and 120),
  code       text,                         -- short label printed on the bin, e.g. "B-03"
  created_at timestamptz not null default now(),
  unique (org_id, id),
  unique (org_id, site_id, id),
  check (parent_id is null or parent_id <> id),
  foreign key (org_id, site_id)            references public.site (org_id, id)              on delete cascade,
  -- parent must be in the SAME org AND the SAME site
  foreign key (org_id, site_id, parent_id) references public.location (org_id, site_id, id) on delete restrict
);
create index location_site_idx   on public.location (site_id);
create index location_parent_idx on public.location (parent_id);

create table public.item (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.org(id) on delete cascade,
  name          text not null check (length(trim(name)) between 1 and 200),
  sku           text,
  description   text,
  unit          text not null default 'ea',
  photo_path    text,                      -- storage object path in bucket "photos": <org_id>/items/<file>
  reorder_point integer check (reorder_point >= 0),
  archived      boolean not null default false,
  created_at    timestamptz not null default now(),
  unique (org_id, id),
  unique (org_id, sku)                     -- NULL skus are allowed to repeat
);
create index item_org_name_idx on public.item (org_id, lower(name));

create table public.stock (
  org_id      uuid not null,
  item_id     uuid not null,
  location_id uuid not null,
  qty         integer not null check (qty >= 0),
  updated_at  timestamptz not null default now(),
  primary key (item_id, location_id),
  -- RESTRICT: you cannot delete an item or a bin that still holds stock — move/remove it first.
  foreign key (org_id, item_id)     references public.item (org_id, id)     on delete restrict,
  foreign key (org_id, location_id) references public.location (org_id, id) on delete restrict
);
create index stock_location_idx on public.stock (location_id);

create table public.movement (
  id               bigint generated always as identity primary key,
  org_id           uuid not null references public.org(id) on delete cascade,
  item_id          uuid not null,
  kind             public.movement_kind not null,
  from_location_id uuid,
  to_location_id   uuid,
  qty              integer not null check (qty >= 0),   -- for 'adjust' this is the NEW counted quantity
  prev_qty         integer,                            -- for 'adjust': quantity before the count
  note             text,
  actor_id         uuid references auth.users(id) on delete set null,
  actor_email      text,
  created_at       timestamptz not null default now(),
  foreign key (org_id, item_id)          references public.item (org_id, id)     on delete restrict,
  -- history survives bin deletion: only the location column is nulled (PG15+ column-list syntax)
  foreign key (org_id, from_location_id) references public.location (org_id, id) on delete set null (from_location_id),
  foreign key (org_id, to_location_id)   references public.location (org_id, id) on delete set null (to_location_id)
);
create index movement_org_time_idx on public.movement (org_id, created_at desc);
create index movement_item_idx     on public.movement (item_id, created_at desc);

-------------------------------------------------------------------------------
-- Guard: no cycles in the location tree (A inside B inside A)
-------------------------------------------------------------------------------
create or replace function public.location_no_cycle() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.parent_id is not null and exists (
    with recursive up as (
      select l.id, l.parent_id from public.location l where l.id = new.parent_id
      union all
      select l.id, l.parent_id from public.location l join up on l.id = up.parent_id
    )
    select 1 from up where up.id = new.id
  ) then
    raise exception 'a location cannot be placed inside itself';
  end if;
  return new;
end $$;

create trigger location_no_cycle
  before insert or update of parent_id on public.location
  for each row execute function public.location_no_cycle();

-------------------------------------------------------------------------------
-- Membership helpers (security definer so policies can consult member without recursion)
-------------------------------------------------------------------------------
create or replace function public.is_member(p_org uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.member m
    where m.org_id = p_org and m.user_id = (select auth.uid())
  );
$$;

create or replace function public.has_role(p_org uuid, p_roles public.member_role[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.member m
    where m.org_id = p_org and m.user_id = (select auth.uid()) and m.role = any (p_roles)
  );
$$;

-------------------------------------------------------------------------------
-- Row-level security
-------------------------------------------------------------------------------
alter table public.org      enable row level security;
alter table public.member   enable row level security;
alter table public.site     enable row level security;
alter table public.location enable row level security;
alter table public.item     enable row level security;
alter table public.stock    enable row level security;
alter table public.movement enable row level security;

-- org: members read; owners/admins rename. Creation only via create_org().
create policy org_select on public.org for select to authenticated using (public.is_member(id));
create policy org_update on public.org for update to authenticated
  using (public.has_role(id, '{owner,admin}')) with check (public.has_role(id, '{owner,admin}'));

-- member: members see the roster. Changes only via RPCs (add_member / remove_member).
create policy member_select on public.member for select to authenticated using (public.is_member(org_id));

-- site / location / item: any member reads + creates + edits; only owners/admins delete.
create policy site_select on public.site for select to authenticated using (public.is_member(org_id));
create policy site_insert on public.site for insert to authenticated with check (public.is_member(org_id));
create policy site_update on public.site for update to authenticated
  using (public.is_member(org_id)) with check (public.is_member(org_id));
create policy site_delete on public.site for delete to authenticated using (public.has_role(org_id, '{owner,admin}'));

create policy location_select on public.location for select to authenticated using (public.is_member(org_id));
create policy location_insert on public.location for insert to authenticated with check (public.is_member(org_id));
create policy location_update on public.location for update to authenticated
  using (public.is_member(org_id)) with check (public.is_member(org_id));
create policy location_delete on public.location for delete to authenticated using (public.has_role(org_id, '{owner,admin}'));

create policy item_select on public.item for select to authenticated using (public.is_member(org_id));
create policy item_insert on public.item for insert to authenticated with check (public.is_member(org_id));
create policy item_update on public.item for update to authenticated
  using (public.is_member(org_id)) with check (public.is_member(org_id));
create policy item_delete on public.item for delete to authenticated using (public.has_role(org_id, '{owner,admin}'));

-- stock / movement: read-only to clients. Writes happen only inside record_movement().
create policy stock_select    on public.stock    for select to authenticated using (public.is_member(org_id));
create policy movement_select on public.movement for select to authenticated using (public.is_member(org_id));

-- anon gets nothing at all
revoke all on all tables in schema public from anon;

-------------------------------------------------------------------------------
-- RPCs
-------------------------------------------------------------------------------
create or replace function public.create_org(p_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
  v_org   uuid;
begin
  if v_uid is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select u.email into v_email from auth.users u where u.id = v_uid;
  insert into public.org (name) values (trim(p_name)) returning id into v_org;
  insert into public.member (org_id, user_id, email, role) values (v_org, v_uid, coalesce(v_email, ''), 'owner');
  return v_org;
end $$;

create or replace function public.add_member(p_org uuid, p_email text, p_role public.member_role default 'staff')
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid;
  v_email text;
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

create or replace function public.remove_member(p_org uuid, p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_role(p_org, '{owner,admin}') then
    raise exception 'only owners and admins can remove members' using errcode = '42501';
  end if;
  if exists (select 1 from public.member where org_id = p_org and user_id = p_user and role = 'owner')
     and (select count(*) from public.member where org_id = p_org and role = 'owner') = 1 then
    raise exception 'cannot remove the last owner';
  end if;
  if exists (select 1 from public.member where org_id = p_org and user_id = p_user and role = 'owner')
     and not public.has_role(p_org, '{owner}') then
    raise exception 'only owners can remove an owner' using errcode = '42501';
  end if;
  delete from public.member where org_id = p_org and user_id = p_user;
end $$;

-- The ONLY way stock changes. Atomic: stock update + audit row in one transaction.
--   receive: +qty into p_to          remove: -qty from p_from
--   move:    p_from → p_to           adjust: set count at p_to to qty (records prev_qty)
create or replace function public.record_movement(
  p_org  uuid,
  p_item uuid,
  p_kind public.movement_kind,
  p_qty  integer,
  p_from uuid default null,
  p_to   uuid default null,
  p_note text default null
) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
  v_prev  integer;
  v_id    bigint;
begin
  if not public.is_member(p_org) then
    raise exception 'not a member of this organization' using errcode = '42501';
  end if;
  if p_qty is null or p_qty < 0 then raise exception 'quantity must be zero or more'; end if;
  if p_kind <> 'adjust' and p_qty = 0 then raise exception 'quantity must be more than zero'; end if;

  -- shape check per kind
  if p_kind = 'receive' and (p_to is null or p_from is not null) then raise exception 'receive needs a destination only'; end if;
  if p_kind = 'remove'  and (p_from is null or p_to is not null) then raise exception 'remove needs a source only'; end if;
  if p_kind = 'move'    and (p_from is null or p_to is null or p_from = p_to) then raise exception 'move needs two different locations'; end if;
  if p_kind = 'adjust'  and (p_to is null or p_from is not null) then raise exception 'adjust needs the counted location only'; end if;

  -- tenant check (composite FKs would also reject, but fail early with a clear message)
  if not exists (select 1 from public.item where id = p_item and org_id = p_org) then
    raise exception 'item not found';
  end if;
  if p_from is not null and not exists (select 1 from public.location where id = p_from and org_id = p_org) then
    raise exception 'source location not found';
  end if;
  if p_to is not null and not exists (select 1 from public.location where id = p_to and org_id = p_org) then
    raise exception 'destination location not found';
  end if;

  if p_kind in ('remove', 'move') then
    update public.stock set qty = qty - p_qty, updated_at = now()
     where item_id = p_item and location_id = p_from and qty >= p_qty;
    if not found then raise exception 'not enough stock at the source location'; end if;
    delete from public.stock where item_id = p_item and location_id = p_from and qty = 0;
  end if;

  if p_kind in ('receive', 'move') then
    insert into public.stock (org_id, item_id, location_id, qty) values (p_org, p_item, p_to, p_qty)
    on conflict (item_id, location_id) do update set qty = public.stock.qty + excluded.qty, updated_at = now();
  end if;

  if p_kind = 'adjust' then
    select qty into v_prev from public.stock where item_id = p_item and location_id = p_to for update;
    v_prev := coalesce(v_prev, 0);
    if p_qty = 0 then
      delete from public.stock where item_id = p_item and location_id = p_to;
    else
      insert into public.stock (org_id, item_id, location_id, qty) values (p_org, p_item, p_to, p_qty)
      on conflict (item_id, location_id) do update set qty = excluded.qty, updated_at = now();
    end if;
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  insert into public.movement (org_id, item_id, kind, from_location_id, to_location_id, qty, prev_qty, note, actor_id, actor_email)
  values (p_org, p_item, p_kind, p_from, p_to, p_qty, v_prev, nullif(trim(p_note), ''), v_uid, v_email)
  returning id into v_id;
  return v_id;
end $$;

-- helpers are for policies/RPCs; don't expose them to anonymous callers
revoke execute on all functions in schema public from anon, public;
grant execute on function public.create_org(text)                                          to authenticated;
grant execute on function public.add_member(uuid, text, public.member_role)                to authenticated;
grant execute on function public.remove_member(uuid, uuid)                                 to authenticated;
grant execute on function public.record_movement(uuid, uuid, public.movement_kind, integer, uuid, uuid, text) to authenticated;
grant execute on function public.is_member(uuid)                                           to authenticated;
grant execute on function public.has_role(uuid, public.member_role[])                      to authenticated;

-------------------------------------------------------------------------------
-- Read views (security_invoker => caller's RLS applies)
-------------------------------------------------------------------------------
create view public.location_view with (security_invoker = true) as
with recursive tree as (
  select l.id, l.org_id, l.site_id, l.parent_id, l.name, l.code, l.name::text as path, 0 as depth
    from public.location l where l.parent_id is null
  union all
  select c.id, c.org_id, c.site_id, c.parent_id, c.name, c.code, t.path || ' › ' || c.name, t.depth + 1
    from public.location c join tree t on c.parent_id = t.id
)
select t.id, t.org_id, t.site_id, t.parent_id, t.name, t.code, t.path, t.depth,
       s.name as site_name, s.name || ' › ' || t.path as full_path
  from tree t join public.site s on s.id = t.site_id;

create view public.stock_view with (security_invoker = true) as
select s.org_id, s.item_id, i.name as item_name, i.sku, i.unit, i.photo_path, i.reorder_point,
       s.location_id, lv.code as location_code, lv.site_id, lv.site_name, lv.full_path as location_path,
       s.qty, s.updated_at
  from public.stock s
  join public.item i           on i.id = s.item_id
  join public.location_view lv on lv.id = s.location_id;

create view public.movement_view with (security_invoker = true) as
select m.id, m.org_id, m.item_id, i.name as item_name, i.unit, m.kind, m.qty, m.prev_qty, m.note,
       m.from_location_id, f.full_path as from_path,
       m.to_location_id,   t.full_path as to_path,
       m.actor_email, m.created_at
  from public.movement m
  join public.item i               on i.id = m.item_id
  left join public.location_view f on f.id = m.from_location_id
  left join public.location_view t on t.id = m.to_location_id;

revoke all on public.location_view, public.stock_view, public.movement_view from anon;

-------------------------------------------------------------------------------
-- Live updates: the main shop sees warehouse changes as they happen
-------------------------------------------------------------------------------
alter publication supabase_realtime add table public.stock, public.movement;

-------------------------------------------------------------------------------
-- Photos: private bucket, objects stored under "<org_id>/..."
-------------------------------------------------------------------------------
insert into storage.buckets (id, name, public) values ('photos', 'photos', false)
on conflict (id) do nothing;

create or replace function public.photo_org(p_name text) returns uuid
language sql immutable set search_path = '' as $$
  select case when split_part(p_name, '/', 1) ~ '^[0-9a-f-]{36}$'
              then split_part(p_name, '/', 1)::uuid end;
$$;
grant execute on function public.photo_org(text) to authenticated;

create policy photos_select on storage.objects for select to authenticated
  using (bucket_id = 'photos' and public.is_member(public.photo_org(name)));
create policy photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'photos' and public.is_member(public.photo_org(name)));
create policy photos_update on storage.objects for update to authenticated
  using (bucket_id = 'photos' and public.is_member(public.photo_org(name)));
create policy photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'photos' and public.has_role(public.photo_org(name), '{owner,admin}'));
