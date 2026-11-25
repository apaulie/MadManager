-- 1) Stock lives on shelves, not directly in aisles.
--    Top-level locations (parent_id is null) are aisles/areas: containers only.
--    Adding/moving stock INTO an aisle, or counting a non-zero qty there, is rejected.
--    Removing/moving OUT of an aisle and counting it to 0 stay allowed, to clean up old data.
-- 2) item_stock_summary: one row per item with total + where it is (powers the Find page),
--    including items that are not stocked anywhere yet.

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

  if p_kind = 'receive' and (p_to is null or p_from is not null) then raise exception 'receive needs a destination only'; end if;
  if p_kind = 'remove'  and (p_from is null or p_to is not null) then raise exception 'remove needs a source only'; end if;
  if p_kind = 'move'    and (p_from is null or p_to is null or p_from = p_to) then raise exception 'move needs two different locations'; end if;
  if p_kind = 'adjust'  and (p_to is null or p_from is not null) then raise exception 'adjust needs the counted location only'; end if;

  if not exists (select 1 from public.item where id = p_item and org_id = p_org) then
    raise exception 'item not found';
  end if;
  if p_from is not null and not exists (select 1 from public.location where id = p_from and org_id = p_org) then
    raise exception 'source location not found';
  end if;
  if p_to is not null and not exists (select 1 from public.location where id = p_to and org_id = p_org) then
    raise exception 'destination location not found';
  end if;

  -- NEW: stock goes on a shelf, never loose in an aisle
  if p_to is not null and (p_kind in ('receive', 'move') or (p_kind = 'adjust' and p_qty > 0))
     and exists (select 1 from public.location where id = p_to and parent_id is null) then
    raise exception 'stock goes on a shelf, not directly in an aisle. Pick a shelf inside it.';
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

create view public.item_stock_summary with (security_invoker = true) as
select i.id as item_id, i.org_id, i.name, i.sku, i.unit, i.reorder_point, i.archived,
       coalesce(sum(s.qty), 0)::int as total_qty,
       count(s.location_id)::int     as location_count,
       coalesce(
         jsonb_agg(jsonb_build_object('location_id', s.location_id, 'path', lv.full_path, 'code', lv.code, 'qty', s.qty)
                   order by lv.full_path) filter (where s.location_id is not null),
         '[]'::jsonb) as locations
  from public.item i
  left join public.stock s          on s.item_id = i.id
  left join public.location_view lv on lv.id = s.location_id
 group by i.id;

revoke all on public.item_stock_summary from anon;

-- 3) Live updates for the catalogue and places too (stock + movement were added in init).
alter publication supabase_realtime add table public.item, public.location, public.site;
