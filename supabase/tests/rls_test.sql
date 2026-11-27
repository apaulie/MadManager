-- Roles, tenant isolation, stock integrity, readable names, short IDs.
-- Run: supabase test db   (everything happens in one transaction that is rolled back)
begin;
create extension if not exists pgtap with schema extensions;
select plan(77);

insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-00000000000a', 'vendor@madmanager.test', 'authenticated', 'authenticated'),
  ('11111111-1111-1111-1111-111111111111', 'alice@alpha.test', 'authenticated', 'authenticated'),  -- admin
  ('44444444-4444-4444-4444-444444444444', 'mia@alpha.test',   'authenticated', 'authenticated'),  -- manager
  ('55555555-5555-5555-5555-555555555555', 'uma@alpha.test',   'authenticated', 'authenticated'),  -- user
  ('66666666-6666-6666-6666-666666666666', 'vic@alpha.test',   'authenticated', 'authenticated'),  -- viewer
  ('33333333-3333-3333-3333-333333333333', 'carl@alpha.test',  'authenticated', 'authenticated'),
  ('22222222-2222-2222-2222-222222222222', 'bob@bravo.test',   'authenticated', 'authenticated');  -- rival admin
insert into public.platform_admin (user_id, note) values ('00000000-0000-0000-0000-00000000000a', 'test vendor');

create function pg_temp.act_as(uid text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.v(k text) returns text language sql as $$ select current_setting('t.' || k) $$;
create function pg_temp.vendor() returns void language sql as $$ select pg_temp.act_as('00000000-0000-0000-0000-00000000000a') $$;
create function pg_temp.alice()  returns void language sql as $$ select pg_temp.act_as('11111111-1111-1111-1111-111111111111') $$;
create function pg_temp.mia()    returns void language sql as $$ select pg_temp.act_as('44444444-4444-4444-4444-444444444444') $$;
create function pg_temp.uma()    returns void language sql as $$ select pg_temp.act_as('55555555-5555-5555-5555-555555555555') $$;
create function pg_temp.vic()    returns void language sql as $$ select pg_temp.act_as('66666666-6666-6666-6666-666666666666') $$;
create function pg_temp.bob()    returns void language sql as $$ select pg_temp.act_as('22222222-2222-2222-2222-222222222222') $$;

set local role authenticated;

-------------------------------------------------------------------- Vendor creates businesses
select pg_temp.bob();
select throws_ok($$ select public.create_org('Rogue Co') $$, '42501', null, 'a non-vendor cannot create a business');
select pg_temp.vendor();
select set_config('t.org_a', public.create_org('Alpha Catering', 'alice@alpha.test'), true);
select set_config('t.org_b', public.create_org('Bravo Bistro', 'bob@bravo.test'), true);
select is((select count(*)::int from public.org), 0, 'the vendor is not a member, so sees no business data');

select pg_temp.alice();
select is((select role::text from public.member where org_id = pg_temp.v('org_a') and email = 'alice@alpha.test'), 'admin',
          'the named person becomes the business admin');
select lives_ok($$ select public.add_member(pg_temp.v('org_a'), 'MIA@alpha.test', 'manager') $$, 'admin adds a manager');
select lives_ok($$ select public.add_member(pg_temp.v('org_a'), 'uma@alpha.test', 'user') $$, 'admin adds a user');
select lives_ok($$ select public.add_member(pg_temp.v('org_a'), 'vic@alpha.test', 'viewer') $$, 'admin adds a viewer');

-------------------------------------------------------------------- Manager builds the structure
-- Warehouse (site) › Aisle B (area) › Shelf 3, Shelf 4 (spots)
select pg_temp.mia();
with ins as (insert into public.site (org_id, name) values (pg_temp.v('org_a'), 'Warehouse') returning id)
select set_config('t.site_a', ins.id, true) from ins;
with ins as (insert into public.area (org_id, site_id, name, code) values (pg_temp.v('org_a'), pg_temp.v('site_a'), 'Aisle B', 'B') returning id)
select set_config('t.area', ins.id, true) from ins;
with ins as (insert into public.spot (org_id, area_id, name, code) values (pg_temp.v('org_a'), pg_temp.v('area'), 'Shelf 3', 'B-03') returning id)
select set_config('t.spot3', ins.id, true) from ins;
with ins as (insert into public.spot (org_id, area_id, name, code) values (pg_temp.v('org_a'), pg_temp.v('area'), 'Shelf 4', 'B-04') returning id)
select set_config('t.spot4', ins.id, true) from ins;
select is((select count(*)::int from public.spot), 2, 'manager creates site, area and spots');
select ok(pg_temp.v('org_a') ~ '^B[0-9]+$' and pg_temp.v('site_a') ~ '^S[0-9]+$' and pg_temp.v('area') ~ '^A[0-9]+$'
          and pg_temp.v('spot3') ~ '^P[0-9]+$', 'IDs are short type-prefixed codes');
select lives_ok($$ update public.org set spot_label = 'Rack', spots_label = 'Racks' where id = pg_temp.v('org_a') $$,
                'manager renames the storage levels');
select is((select spot_label from public.org where id = pg_temp.v('org_a')), 'Rack', 'storage names changed');

-------------------------------------------------------------------- User: day-to-day stock work
select pg_temp.uma();
with ins as (insert into public.item (org_id, name, sku) values (pg_temp.v('org_a'), 'Folding table', 'TBL-6') returning id)
select set_config('t.item', ins.id, true) from ins;
select ok(pg_temp.v('item') ~ '^I[0-9]+$', 'user creates a catalogue item');
select throws_ok($$ insert into public.item (id, org_id, name) values ('X9', pg_temp.v('org_a'), 'bad id') $$,
                 '23514', null, 'IDs must match their prefix format');

select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 10, null, pg_temp.v('area')) $$,
                 'P0001', 'destination spot not found (stock lives in spots, not areas)', 'cannot stock an area directly');
select lives_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 10, null, pg_temp.v('spot3')) $$,
                'user receives 10 tables into a spot');
select is((select qty from public.stock where spot_id = pg_temp.v('spot3')), 10, 'stock is 10');
select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'remove', 11, pg_temp.v('spot3'), null) $$,
                 'P0001', 'not enough stock at the source spot', 'cannot remove more than on hand');
select lives_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'move', 4, pg_temp.v('spot3'), pg_temp.v('spot4')) $$,
                'user moves 4 to the other spot');
select results_eq($$ select qty from public.stock_view where item_id = pg_temp.v('item') order by qty $$,
                  $$ values (4), (6) $$, 'stock split 6 / 4 after move');
select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'adjust', 5, null, pg_temp.v('spot3')) $$,
                 'P0001', 'a count correction needs a note saying why', 'user count correction without a note is refused');
select lives_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'adjust', 5, null, pg_temp.v('spot3'), 'one was broken') $$,
                'user count correction with a note works');
select is((select prev_qty from public.movement where kind = 'adjust'), 6, 'adjust records previous qty');
select is((select count(*)::int from public.movement), 3, 'every change logged (rejected attempts are not)');
select ok((select bool_and(id ~ '^M[0-9]+$') from public.movement), 'history IDs are M-codes');
select is((select total_qty from public.item_stock_summary where item_id = pg_temp.v('item')), 9, 'summary totals across spots');

-- what a user may NOT do
select throws_ok($$ insert into public.area (org_id, site_id, name) values (pg_temp.v('org_a'), pg_temp.v('site_a'), 'Aisle C') $$,
                 '42501', null, 'user cannot create areas');
update public.spot set name = 'Hacked' where id = pg_temp.v('spot4');
select is((select name from public.spot where id = pg_temp.v('spot4')), 'Shelf 4', 'user cannot rename spots (RLS no-op)');
delete from public.item where id = pg_temp.v('item');
select is((select count(*)::int from public.item), 1, 'user cannot delete items (RLS no-op)');
select throws_ok($$ update public.item set archived = true where id = pg_temp.v('item') $$,
                 '42501', 'only managers and admins can archive items', 'user cannot archive items');
update public.org set spot_label = 'Hacked' where id = pg_temp.v('org_a');
select is((select spot_label from public.org where id = pg_temp.v('org_a')), 'Rack', 'user cannot change storage names (RLS no-op)');
select throws_ok($$ select public.add_member(pg_temp.v('org_a'), 'carl@alpha.test', 'user') $$, '42501', null, 'user cannot add people');
select throws_ok($$ insert into public.stock (org_id, item_id, spot_id, qty) values (pg_temp.v('org_a'), pg_temp.v('item'), pg_temp.v('spot4'), 999) $$,
                 '42501', null, 'nobody writes stock directly');
select throws_ok($$ insert into public.movement (org_id, item_id, kind, qty) values (pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 1) $$,
                 '42501', null, 'nobody forges history rows');

-------------------------------------------------------------------- Viewer: read only
select pg_temp.vic();
select is((select count(*)::int from public.stock_view), 2, 'viewer sees stock');
select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 1, null, pg_temp.v('spot3')) $$,
                 '42501', null, 'viewer cannot record stock changes');
select throws_ok($$ insert into public.item (org_id, name) values (pg_temp.v('org_a'), 'Chair') $$, '42501', null, 'viewer cannot create items');
update public.item set name = 'Hacked' where id = pg_temp.v('item');
select is((select name from public.item where id = pg_temp.v('item')), 'Folding table', 'viewer cannot edit items (RLS no-op)');

-------------------------------------------------------------------- Manager limits
select pg_temp.mia();
select throws_ok($$ select public.add_member(pg_temp.v('org_a'), 'carl@alpha.test', 'manager') $$,
                 '42501', null, 'manager cannot make someone a manager');
select lives_ok($$ select public.add_member(pg_temp.v('org_a'), 'carl@alpha.test', 'user') $$, 'manager adds a user');
select lives_ok($$ select public.remove_member(pg_temp.v('org_a'), '33333333-3333-3333-3333-333333333333') $$, 'manager removes a user');
select throws_ok($$ select public.remove_member(pg_temp.v('org_a'), '11111111-1111-1111-1111-111111111111') $$,
                 '42501', null, 'manager cannot remove an admin');
select throws_ok($$ select public.add_member(pg_temp.v('org_a'), 'alice@alpha.test', 'user') $$,
                 '42501', null, 'manager cannot demote an admin');
select throws_ok($$ select public.delete_org(pg_temp.v('org_a')) $$, '42501', null, 'manager cannot delete the business');
select throws_ok($$ select public.create_org('Mia Co') $$, '42501', null, 'manager cannot create a business');
select throws_ok($$ delete from public.spot where id = pg_temp.v('spot3') $$, '23503', null, 'a spot holding stock cannot be deleted');

-------------------------------------------------------------------- Organization info + contacts
select throws_ok($$ update public.org set phone = '555-0100' where id = pg_temp.v('org_a') $$,
                 '42501', 'only admins can change the business information', 'manager cannot change business info');
update public.site set contact_name = 'Wally Warehouse', contact_phone = '555-0199' where id = pg_temp.v('site_a');
select pg_temp.alice();
select lives_ok($$ update public.org set phone = '555-0100', contact_name = 'Alice A', contact_phone = '555-0101'
                    where id = pg_temp.v('org_a') $$, 'admin edits business info and main contact');
insert into public.org_private (org_id, notes) values (pg_temp.v('org_a'), 'gate code 1234');
select is((select notes from public.org_private where org_id = pg_temp.v('org_a')), 'gate code 1234', 'admin reads admin notes');
select pg_temp.vic();
select is((select contact_phone from public.org where id = pg_temp.v('org_a')), '555-0101', 'viewer sees the main contact');
select is((select contact_phone from public.site where id = pg_temp.v('site_a')), '555-0199', 'viewer sees the site manager phone');
select is((select count(*)::int from public.org_private), 0, 'viewer cannot see admin notes');
select pg_temp.uma();
select throws_ok($$ insert into public.org_private (org_id, notes) values (pg_temp.v('org_a'), 'x') $$, '42501', null,
                 'user cannot write admin notes');
select pg_temp.mia();
select is((select count(*)::int from public.org_private), 0, 'manager cannot see admin notes');

-------------------------------------------------------------------- Hardening: size limits
select throws_ok($$ select public.record_movement(pg_temp.v('org_a'), pg_temp.v('item'), 'receive', 1, null, pg_temp.v('spot4'), repeat('x', 501)) $$,
                 '23514', null, 'oversized movement note is rejected');
select throws_ok($$ update public.item set description = repeat('x', 2001) where id = pg_temp.v('item') $$,
                 '23514', null, 'oversized item description is rejected');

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

-------------------------------------------------------------------- Bob (rival business) attacks Alpha
select pg_temp.bob();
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
select throws_ok($$ select public.add_member(pg_temp.v('org_a'), 'bob@bravo.test', 'admin') $$,
                 '42501', null, 'bob cannot add himself to alpha');
select throws_ok($$ select public.delete_org(pg_temp.v('org_a')) $$, '42501', null, 'outsider cannot delete the business');
select throws_ok($$ select public.purge_org(pg_temp.v('org_a')) $$, '42501', null, 'purge_org is not callable by clients');

-------------------------------------------------------------------- Admin
select pg_temp.alice();
select throws_ok($$ select public.remove_member(pg_temp.v('org_a'), '11111111-1111-1111-1111-111111111111') $$,
                 'P0001', 'cannot remove the last admin', 'the last admin cannot be removed');
select lives_ok($$ select public.delete_org(pg_temp.v('org_a')) $$, 'admin deletes the business (stock, history, areas, spots)');
reset role;
select is((select count(*)::int from public.spot where org_id = pg_temp.v('org_a'))
        + (select count(*)::int from public.movement where org_id = pg_temp.v('org_a'))
        + (select count(*)::int from public.member where org_id = pg_temp.v('org_a'))
        + (select count(*)::int from public.org where id = pg_temp.v('org_a')), 0, 'nothing of the business is left behind');

-- storage settings are only readable by the DB owner
select is((select file_size_limit from storage.buckets where id = 'photos'), 5242880::bigint, 'photo uploads capped at 5 MB');
select is((select allowed_mime_types from storage.buckets where id = 'photos'), array['image/jpeg','image/png','image/webp'],
          'photo uploads limited to JPEG/PNG/WebP');
select * from finish();
rollback;
