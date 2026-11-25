-- Tenant-isolation + stock-integrity tests. Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(37);

insert into auth.users (id, email, aud, role) values
  ('11111111-1111-1111-1111-111111111111', 'alice@alpha.test', 'authenticated', 'authenticated'),
  ('22222222-2222-2222-2222-222222222222', 'bob@bravo.test',   'authenticated', 'authenticated'),
  ('33333333-3333-3333-3333-333333333333', 'carl@alpha.test',  'authenticated', 'authenticated');

create function pg_temp.act_as(uid text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
$$;

set local role authenticated;

-------------------------------------------------------------------- Alice builds org Alpha
select pg_temp.act_as('11111111-1111-1111-1111-111111111111');
select set_config('t.org_a', public.create_org('Alpha Catering')::text, true);
with ins as (insert into public.site (org_id, name) values (current_setting('t.org_a')::uuid, 'Warehouse') returning id)
select set_config('t.site_a', ins.id::text, true) from ins;
with ins as (insert into public.location (org_id, site_id, name, code)
        values (current_setting('t.org_a')::uuid, current_setting('t.site_a')::uuid, 'Aisle B', 'B') returning id)
select set_config('t.loc1', ins.id::text, true) from ins;
with ins as (insert into public.location (org_id, site_id, parent_id, name, code)
        values (current_setting('t.org_a')::uuid, current_setting('t.site_a')::uuid, current_setting('t.loc1')::uuid, 'Shelf 3', 'B-03') returning id)
select set_config('t.loc2', ins.id::text, true) from ins;
with ins as (insert into public.location (org_id, site_id, parent_id, name, code)
        values (current_setting('t.org_a')::uuid, current_setting('t.site_a')::uuid, current_setting('t.loc1')::uuid, 'Shelf 4', 'B-04') returning id)
select set_config('t.loc3', ins.id::text, true) from ins;
with ins as (insert into public.item (org_id, name, sku) values (current_setting('t.org_a')::uuid, 'Folding table', 'TBL-6') returning id)
select set_config('t.item', ins.id::text, true) from ins;

-- loc1 = Aisle B (top level, container only) · loc2 = Shelf 3 · loc3 = Shelf 4
select throws_ok($$ select public.record_movement(current_setting('t.org_a')::uuid, current_setting('t.item')::uuid,
                    'receive', 10, null, current_setting('t.loc1')::uuid) $$,
                 'P0001', 'stock goes on a shelf, not directly in an aisle. Pick a shelf inside it.', 'cannot stock an aisle directly');
select lives_ok($$ select public.record_movement(current_setting('t.org_a')::uuid, current_setting('t.item')::uuid,
                    'receive', 10, null, current_setting('t.loc2')::uuid) $$, 'alice receives 10 tables onto a shelf');
select is((select qty from public.stock where location_id = current_setting('t.loc2')::uuid), 10, 'stock is 10');

select throws_ok($$ select public.record_movement(current_setting('t.org_a')::uuid, current_setting('t.item')::uuid,
                    'remove', 11, current_setting('t.loc2')::uuid, null) $$,
                 'P0001', 'not enough stock at the source location', 'cannot remove more than on hand');

select lives_ok($$ select public.record_movement(current_setting('t.org_a')::uuid, current_setting('t.item')::uuid,
                    'move', 4, current_setting('t.loc2')::uuid, current_setting('t.loc3')::uuid) $$, 'move 4 to the other shelf');
select results_eq($$ select qty from public.stock_view where item_id = current_setting('t.item')::uuid order by qty $$,
                  $$ values (4), (6) $$, 'stock split 6 / 4 after move');

select lives_ok($$ select public.record_movement(current_setting('t.org_a')::uuid, current_setting('t.item')::uuid,
                    'adjust', 5, null, current_setting('t.loc2')::uuid, 'cycle count') $$, 'count adjust to 5');
select is((select prev_qty from public.movement where kind = 'adjust'), 6, 'adjust records previous qty');
select is((select count(*)::int from public.movement), 3, 'every change logged (rejected attempts are not)');
select is((select total_qty from public.item_stock_summary where item_id = current_setting('t.item')::uuid), 9,
          'summary totals across shelves (5 + 4)');

select throws_ok($$ insert into public.stock (org_id, item_id, location_id, qty)
                    values (current_setting('t.org_a')::uuid, current_setting('t.item')::uuid, current_setting('t.loc2')::uuid, 999) $$,
                 '42501', null, 'clients cannot write stock directly');
select throws_ok($$ insert into public.movement (org_id, item_id, kind, qty)
                    values (current_setting('t.org_a')::uuid, current_setting('t.item')::uuid, 'receive', 1) $$,
                 '42501', null, 'clients cannot forge audit rows');

select throws_ok($$ update public.location set parent_id = current_setting('t.loc2')::uuid where id = current_setting('t.loc1')::uuid $$,
                 'P0001', 'a location cannot be placed inside itself', 'location cycles rejected');

-------------------------------------------------------------------- Bob (org Bravo) attacks Alpha
select pg_temp.act_as('22222222-2222-2222-2222-222222222222');
select set_config('t.org_b', public.create_org('Bravo Bistro')::text, true);
with ins as (insert into public.site (org_id, name) values (current_setting('t.org_b')::uuid, 'Back room') returning id)
select set_config('t.site_b', ins.id::text, true) from ins;

select is((select count(*)::int from public.item where org_id = current_setting('t.org_a')::uuid), 0, 'bob cannot read alpha items');
select is((select count(*)::int from public.stock_view), 0, 'bob sees no stock through the view');
select is((select count(*)::int from public.movement_view), 0, 'bob sees no movement history');
select is((select count(*)::int from public.item_stock_summary), 0, 'bob sees no item summaries');
select throws_ok($$ select public.record_movement(current_setting('t.org_a')::uuid, current_setting('t.item')::uuid,
                    'remove', 1, current_setting('t.loc1')::uuid, null) $$,
                 '42501', null, 'bob cannot move alpha stock');
select throws_ok($$ insert into public.location (org_id, site_id, name)
                    values (current_setting('t.org_a')::uuid, current_setting('t.site_a')::uuid, 'pwned') $$,
                 '42501', null, 'bob cannot insert into alpha');
select throws_ok($$ insert into public.location (org_id, site_id, parent_id, name)
                    values (current_setting('t.org_b')::uuid, current_setting('t.site_b')::uuid, current_setting('t.loc1')::uuid, 'smuggle') $$,
                 '23503', null, 'composite FK blocks cross-tenant parent reference');
select throws_ok($$ select public.record_movement(current_setting('t.org_b')::uuid, current_setting('t.item')::uuid,
                    'receive', 1, null, current_setting('t.loc1')::uuid) $$,
                 'P0001', 'item not found', 'bob cannot use alpha ids under his own org');
select throws_ok($$ select public.add_member(current_setting('t.org_a')::uuid, 'bob@bravo.test', 'owner') $$,
                 '42501', null, 'bob cannot add himself to alpha');

-------------------------------------------------------------------- Carl joins Alpha as staff
select pg_temp.act_as('11111111-1111-1111-1111-111111111111');
select public.add_member(current_setting('t.org_a')::uuid, 'CARL@alpha.test', 'staff');
select pg_temp.act_as('33333333-3333-3333-3333-333333333333');
select is((select count(*)::int from public.item), 1, 'staff carl sees alpha items');
delete from public.item where id = current_setting('t.item')::uuid;
select is((select count(*)::int from public.item), 1, 'staff cannot delete items (RLS no-op)');
select throws_ok($$ select public.add_member(current_setting('t.org_a')::uuid, 'bob@bravo.test', 'staff') $$,
                 '42501', null, 'staff cannot add members');

-------------------------------------------------------------------- Readable names (Studio / SQL users)
select pg_temp.act_as('11111111-1111-1111-1111-111111111111');
select is((select item_name from public.stock where location_id = current_setting('t.loc2')::uuid), 'Folding table',
          'stock row carries the item name');
select is((select location_path from public.stock where location_id = current_setting('t.loc2')::uuid), 'Warehouse › Aisle B › Shelf 3',
          'stock row carries the location path');
select is((select to_path from public.movement where kind = 'receive'), 'Warehouse › Aisle B › Shelf 3',
          'movement row carries the destination path');
update public.location set name = 'Aisle Z' where id = current_setting('t.loc1')::uuid;
select is((select location_path from public.stock where location_id = current_setting('t.loc2')::uuid), 'Warehouse › Aisle Z › Shelf 3',
          'renaming an aisle re-paths shelves and their stock');
update public.site set name = 'Depot' where id = current_setting('t.site_a')::uuid;
select is((select full_path from public.location where id = current_setting('t.loc2')::uuid), 'Depot › Aisle Z › Shelf 3',
          'renaming a site re-paths every location under it');
update public.item set name = 'Banquet table' where id = current_setting('t.item')::uuid;
select is((select count(*)::int from public.movement where item_name = 'Banquet table'), 3,
          'renaming an item updates its history rows');
update public.location set full_path = 'fake' where id = current_setting('t.loc2')::uuid;
select is((select full_path from public.location where id = current_setting('t.loc2')::uuid), 'Depot › Aisle Z › Shelf 3',
          'clients cannot spoof full_path');

-------------------------------------------------------------------- Deleting a business
select pg_temp.act_as('33333333-3333-3333-3333-333333333333');
select throws_ok($$ select public.delete_org(current_setting('t.org_a')::uuid) $$, '42501', null, 'staff cannot delete the business');
select pg_temp.act_as('22222222-2222-2222-2222-222222222222');
select throws_ok($$ select public.delete_org(current_setting('t.org_a')::uuid) $$, '42501', null, 'outsider cannot delete the business');
select throws_ok($$ select public.purge_org(current_setting('t.org_a')::uuid) $$, '42501', null, 'purge_org is not callable by clients');
select pg_temp.act_as('11111111-1111-1111-1111-111111111111');
select lives_ok($$ select public.delete_org(current_setting('t.org_a')::uuid) $$, 'owner deletes the business (stock, history, nested shelves)');
reset role;
select is((select count(*)::int from public.location where org_id = current_setting('t.org_a')::uuid)
        + (select count(*)::int from public.movement where org_id = current_setting('t.org_a')::uuid)
        + (select count(*)::int from public.org where id = current_setting('t.org_a')::uuid), 0, 'nothing of the business is left behind');

select * from finish();
rollback;
