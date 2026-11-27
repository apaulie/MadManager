-- Security hardening from the pre-IT-review audit (2026-11-27).
--
-- 1) Length limits on every user-entered free-text column (stops multi-megabyte junk
--    rows that bloat the DB and break the UI). Trigger-maintained name/path copies and
--    ID columns are already bounded by their sources / format checks.
-- 2) Photos bucket accepts only JPEG/PNG/WebP up to 5 MB. Without this a user could upload
--    an HTML or SVG file with script in it and share its link (stored XSS on the storage domain).

alter table public.area     add constraint area_code_len         check (length(code) <= 40);
alter table public.spot     add constraint spot_code_len         check (length(code) <= 40);
alter table public.site     add constraint site_address_len      check (length(address) <= 300);
alter table public.item     add constraint item_sku_len          check (length(sku) <= 80),
                            add constraint item_unit_len         check (length(unit) between 1 and 20),
                            add constraint item_description_len  check (length(description) <= 2000),
                            add constraint item_photo_path_len   check (length(photo_path) <= 300);
alter table public.movement add constraint movement_note_len     check (length(note) <= 500);
alter table public.platform_admin add constraint platform_admin_note_len check (length(note) <= 200);

update storage.buckets
   set file_size_limit = 5 * 1024 * 1024,
       allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
 where id = 'photos';
