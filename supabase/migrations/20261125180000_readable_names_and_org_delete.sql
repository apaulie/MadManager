-- 1) Human-readable names stored on every table that otherwise only holds UUIDs,
--    so rows make sense in Supabase Studio / any SQL client:
--      location.full_path                         "Warehouse › Aisle B › Shelf 3"
--      stock.item_name, stock.location_path
--      movement.item_name, movement.from_path, movement.to_path
--    Kept in sync by triggers (insert + rename of item / site / location). Clients can't
--    spoof them: stock/movement aren't client-writable, and location.full_path is
--    recomputed by a BEFORE trigger on every insert/update.
-- 2) delete_org(): owner-only "delete this business and everything in it", in the
--    order the protective RESTRICT foreign keys require. purge_org() is the
--    unchecked worker, callable only by the database owner (maintenance/cleanup).

-------------------------------------------------------------------------------
-- 1) readable name columns
-------------------------------------------------------------------------------
alter table public.location add column full_path text;
alter table public.stock    add column item_name text, add column location_path text;
alter table public.movement add column item_name text, add column from_path text, add column to_path text;

comment on column public.location.full_path     is 'Site › aisle › shelf path, maintained by trigger';
comment on column public.stock.item_name         is 'Item name, maintained by trigger';
comment on column public.stock.location_path     is 'Location path, maintained by trigger';
comment on column public.movement.item_name      is 'Item name, maintained by trigger';
comment on column public.movement.from_path      is 'Source location path, maintained by trigger';
comment on column public.movement.to_path        is 'Destination location path, maintained by trigger';

-- location: compute own path from parent (or site) on insert / rename / re-parent
create or replace function public.location_set_path() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_prefix text;
begin
  if new.parent_id is null then
    select s.name into v_prefix from public.site s where s.id = new.site_id;
  else
    select l.full_path into v_prefix from public.location l where l.id = new.parent_id;
  end if;
  new.full_path := coalesce(v_prefix, '?') || ' › ' || new.name;
  return new;
end $$;

-- fires on EVERY update (not just name/parent) so a client can't write a fake full_path;
-- propagation below also flows through here, recomputing from the already-updated parent.
create trigger location_set_path
  before insert or update on public.location
  for each row execute function public.location_set_path();

-- location path changed → push to children (recurses down the tree) and to stock/movement
create or replace function public.location_propagate_path() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.location c set full_path = new.full_path || ' › ' || c.name where c.parent_id = new.id;
  update public.stock    set location_path = new.full_path where location_id = new.id;
  update public.movement set from_path     = new.full_path where from_location_id = new.id;
  update public.movement set to_path       = new.full_path where to_location_id = new.id;
  return null;
end $$;

-- plain AFTER UPDATE (not "UPDATE OF full_path"): the path usually changes inside the
-- BEFORE trigger, and column-list triggers only fire for columns named in the UPDATE's SET.
create trigger location_propagate_path
  after update on public.location
  for each row when (old.full_path is distinct from new.full_path)
  execute function public.location_propagate_path();

-- site renamed → re-path its top-level aisles (which cascades down)
create or replace function public.site_propagate_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.location set full_path = new.name || ' › ' || name
   where site_id = new.id and parent_id is null;
  return null;
end $$;

create trigger site_propagate_name
  after update of name on public.site
  for each row when (old.name is distinct from new.name)
  execute function public.site_propagate_name();

-- item renamed → stock + movement
create or replace function public.item_propagate_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.stock    set item_name = new.name where item_id = new.id;
  update public.movement set item_name = new.name where item_id = new.id;
  return null;
end $$;

create trigger item_propagate_name
  after update of name on public.item
  for each row when (old.name is distinct from new.name)
  execute function public.item_propagate_name();

-- stock / movement: fill names on insert
create or replace function public.stock_set_names() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select i.name into new.item_name from public.item i where i.id = new.item_id;
  select l.full_path into new.location_path from public.location l where l.id = new.location_id;
  return new;
end $$;

create trigger stock_set_names
  before insert or update of item_id, location_id on public.stock
  for each row execute function public.stock_set_names();

create or replace function public.movement_set_names() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select i.name into new.item_name from public.item i where i.id = new.item_id;
  if new.from_location_id is not null then
    select l.full_path into new.from_path from public.location l where l.id = new.from_location_id;
  end if;
  if new.to_location_id is not null then
    select l.full_path into new.to_path from public.location l where l.id = new.to_location_id;
  end if;
  return new;
end $$;

create trigger movement_set_names
  before insert on public.movement
  for each row execute function public.movement_set_names();

-- trigger functions are not callable as RPCs
revoke execute on function public.location_set_path(), public.location_propagate_path(),
  public.site_propagate_name(), public.item_propagate_name(),
  public.stock_set_names(), public.movement_set_names() from public, anon, authenticated;

-- backfill existing rows (top-level first; children follow through the propagate trigger)
update public.location l set full_path = s.name || ' › ' || l.name
  from public.site s where s.id = l.site_id and l.parent_id is null;
update public.stock s set item_name = i.name from public.item i where i.id = s.item_id;
update public.stock s set location_path = l.full_path from public.location l where l.id = s.location_id;
update public.movement m set item_name = i.name from public.item i where i.id = m.item_id;
update public.movement m set from_path = l.full_path from public.location l where l.id = m.from_location_id;
update public.movement m set to_path   = l.full_path from public.location l where l.id = m.to_location_id;

-------------------------------------------------------------------------------
-- 2) deleting a whole business
-------------------------------------------------------------------------------
create or replace function public.purge_org(p_org uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.stock    where org_id = p_org;
  delete from public.movement where org_id = p_org;
  -- locations leaf-first (parent FK is RESTRICT)
  loop
    delete from public.location l
     where l.org_id = p_org
       and not exists (select 1 from public.location c where c.parent_id = l.id);
    exit when not found;
  end loop;
  delete from public.org where id = p_org;   -- cascades site, item, member
end $$;

revoke execute on function public.purge_org(uuid) from public, anon, authenticated;

create or replace function public.delete_org(p_org uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.has_role(p_org, '{owner}') then
    raise exception 'only an owner can delete the business' using errcode = '42501';
  end if;
  perform public.purge_org(p_org);
end $$;

revoke execute on function public.delete_org(uuid) from public, anon;
grant  execute on function public.delete_org(uuid) to authenticated;
