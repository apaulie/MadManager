-- Tenant isolation, stock integrity, readable names, short IDs (schema v2).
-- Run: supabase test db   (everything happens in one transaction that is rolled back)
begin;
create extension if not exists pgtap with schema extensions;
select plan(40);

insert into auth.users (id, email, aud, role) values
  ('11111111-1111-1111-1111-111111111111', 'alice@alpha.test', 'authenticated', 'authenticated'),
  ('22222222-2222-2222-2222-222222222222', 'bob@bravo.test',   'authenticated', 'authenticated'),
  ('33333333-3333-3333-3333-333333333333', 'carl@alpha.test',  'authenticated', 'authenticated');

create function pg_temp.act_as(uid text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.v(k text) returns text language sql as $$ select current_setting('t.' || k) $$;

set local role authenticated;

-------------------------------------------------------------------- Alice builds business Alpha
-- Warehouse (site) › Aisle B (area) › Shelf 3, Shelf 4 (spots)
select pg_temp.act_as('11111111-1111-1111-1111-111111111111');
select set_config('t.org_a', public.create_org('Alpha Catering'), true);
with ins as (insert into public.site (org_id, name) values (pg_temp.v('org_a'), 'Warehouse') returning id)
select set_config('t.site_a', ins.id, true) from ins;
with ins as (insert into public.area (org_id, site_id, name, code) values (pg_temp.v('org_a'), pg_temp.v('site_a'), 'Aisle B', 'B') returning id)
select set_config('t.area', ins.id, true) from ins;
with ins as (insert into public.spot (org_id, area_id, name, code) values (pg_temp.v('org_a'), pg_temp.v('area'), 'Shelf 3', 'B-03') returning id)
select set_config('t.spot3', ins.id, true) from ins;
with ins as (insert into public.spot (org_id, area_id, name, code) values (pg_temp.v('org_a'), pg_temp.v('area'), 'Shelf 4', 'B-04') returning id)
select set_config('t.spot4', ins.id, true) from ins;
with ins as (insert into public.item (org_id, name, sku) values (pg_temp.v('org_a'), 'Folding table', 'TBL-6') returning id)
select set_config('t.item', ins.id, true) from ins;

select ok(pg_temp.v('org_a') ~ '^B[0-9]+$' and pg_temp.v('site_a') ~ '^S[0-9]+$' and pg_temp.v('area') ~ '^A[0-9]+$'
          and pg_temp.v('spot3') ~ '^P[0-9]+$' and pg_temp.v('item') ~ '^I[0-9]+$', 'IDs are short type-prefixed codes');
select throws_ok($$ insert into public.item (id, org_id, name) values ('X9', pg_temp.v('org_a'), 'bad id') $$,
                 '23514', null, 'IDs must match their prefix format');

select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 10, null, pg_temp.v('area')) $$,
                 'P0001', 'destination spot not found (stock lives in spots, not areas)', 'cannot stock an area directly');
select lives_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 10, null, pg_temp.v('spot3')) $$,
                'alice receives 10 tables into a spot');
select is((select qty from public.stock where spot_id = pg_temp.v('spot3')), 10, 'stock is 10');
select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'remove', 11, pg_temp.v('spot3'), null) $$,
                 'P0001', 'not enough stock at the source spot', 'cannot remove more than on hand');
select lives_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'move', 4, pg_temp.v('spot3'), pg_temp.v('spot4')) $$,
                'move 4 to the other spot');
select results_eq($$ select qty from public.stock_view where item_id = pg_temp.v('item') order by qty $$,
                  $$ values (4), (6) $$, 'stock split 6 / 4 after move');
select lives_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'adjust', 5, null, pg_temp.v('spot3'), 'cycle count') $$,
                'count adjust to 5');
select is((select prev_qty from public.movement where kind = 'adjust'), 6, 'adjust records previous qty');
select is((select count(*)::int from public.movement), 3, 'every change logged (rejected attempts are not)');
select ok((select bool_and(id ~ '^M[0-9]+$') from public.movement), 'history IDs are M-codes');
select is((select total_qty from public.item_stock_summary where item_id = pg_temp.v('item')), 9, 'summary totals across spots');

select throws_ok($$ insert into public.stock (org_id, item_id, spot_id, qty) values (pg_temp.v('org_a'), pg_temp.v('item'), pg_temp.v('spot4'), 999) $$,
                 '42501', null, 'clients cannot write stock directly');
select throws_ok($$ insert into public.movement (org_id, item_id, kind, qty) values (pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 1) $$,
                 '42501', null, 'clients cannot forge history rows');
select throws_ok($$ delete from public.spot where id = pg_temp.v('spot3') $$, '23503', null,
                 'a spot holding stock cannot be deleted');

-------------------------------------------------------------------- Readable names
select is((select item_name from public.stock where spot_id = pg_temp.v('spot3')), 'Folding table', 'stock row carries the item name');
select is((select spot_path from public.stock where spot_id = pg_temp.v('spot3')), 'Warehouse › Aisle B › Shelf 3', 'stock row carries the spot path');
select is((select to_path from public.movement where kind = 'receive'), 'Warehouse › Aisle B › Shelf 3', 'history row carries the path');
update public.area set name = 'Aisle Z' where id = pg_temp.v('area');
select is((select spot_path from public.stock where spot_id = pg_temp.v('spot3')), 'Warehouse › Aisle Z › Shelf 3',
          'renaming an area re-paths its spots, stock and history');
update public.site set name = 'Depot' where id = pg_temp.v('site_a');
select is((select full_path from public.spot where id = pg_temp.v('spot4')), 'Depot › Aisle Z › Shelf 4', 'renaming a site re-paths everything under it');
update public.item set name = 'Banquet table' where id = pg_temp.v('item');
select is((select count(*)::int from public.movement where item_name = 'Banquet table'), 3, 'renaming an item updates its history');
update public.spot set full_path = 'fake' where id = pg_temp.v('spot3');
select is((select full_path from public.spot where id = pg_temp.v('spot3')), 'Depot › Aisle Z › Shelf 3', 'clients cannot spoof full_path');

-------------------------------------------------------------------- Bob (business Bravo) attacks Alpha
select pg_temp.act_as('22222222-2222-2222-2222-222222222222');
select set_config('t.org_b', public.create_org('Bravo Bistro'), true);
with ins as (insert into public.site (org_id, name) values (pg_temp.v('org_b'), 'Back room') returning id)
select set_config('t.site_b', ins.id, true) from ins;

select is((select count(*)::int from public.item where org_id = pg_temp.v('org_a')), 0, 'bob cannot read alpha items');
select is((select count(*)::int from public.stock_view), 0, 'bob sees no stock through the view');
select is((select count(*)::int from public.movement_view), 0, 'bob sees no history');
select is((select count(*)::int from public.location_view), 0, 'bob sees no areas/spots');
select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'remove', 1, pg_temp.v('spot3'), null) $$,
                 '42501', null, 'bob cannot move alpha stock');
select throws_ok($$ insert into public.area (org_id, site_id, name) values (pg_temp.v('org_a'), pg_temp.v('site_a'), 'pwned') $$,
                 '42501', null, 'bob cannot insert into alpha');
select throws_ok($$ insert into public.area (org_id, site_id, name) values (pg_temp.v('org_b'), pg_temp.v('site_a'), 'smuggle') $$,
                 '23503', null, 'composite FK blocks pointing at another business''s site');
select throws_ok($$ select public.record_movement(pg_temp.v('org_b'), pg_temp.v('item'), 'receive', 1, null, pg_temp.v('spot3')) $$,
                 'P0001', 'item not found', 'bob cannot use alpha IDs under his own business');
select throws_ok($$ select public.add_member(pg_temp.v('org_a'), 'bob@bravo.test', 'owner') $$,
                 '42501', null, 'bob cannot add himself to alpha');
select throws_ok($$ select public.delete_org(pg_temp.v('org_a')) $$, '42501', null, 'outsider cannot delete the business');
select throws_ok($$ select public.purge_org(pg_temp.v('org_a')) $$, '42501', null, 'purge_org is not callable by clients');

-------------------------------------------------------------------- Carl joins Alpha as staff
select pg_temp.act_as('11111111-1111-1111-1111-111111111111');
select public.add_member(pg_temp.v('org_a'), 'CARL@alpha.test', 'staff');
update public.org set spot_label = 'Rack', spots_label = 'Racks' where id = pg_temp.v('org_a');
select pg_temp.act_as('33333333-3333-3333-3333-333333333333');
select is((select count(*)::int from public.item), 1, 'staff carl sees alpha items');
select is((select spot_label from public.org where id = pg_temp.v('org_a')), 'Rack', 'owners rename the storage levels');
delete from public.item where id = pg_temp.v('item');
select is((select count(*)::int from public.item), 1, 'staff cannot delete items (RLS no-op)');
select throws_ok($$ select public.delete_org(pg_temp.v('org_a')) $$, '42501', null, 'staff cannot delete the business');

-------------------------------------------------------------------- Owner deletes the business
select pg_temp.act_as('11111111-1111-1111-1111-111111111111');
select lives_ok($$ select public.delete_org(pg_temp.v('org_a')) $$, 'owner deletes the business (stock, history, areas, spots)');
reset role;
select is((select count(*)::int from public.spot where org_id = pg_temp.v('org_a'))
        + (select count(*)::int from public.movement where org_id = pg_temp.v('org_a'))
        + (select count(*)::int from public.org where id = pg_temp.v('org_a')), 0, 'nothing of the business is left behind');

select * from finish();
rollback;
