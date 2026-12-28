# MadManager

**Know what's in every storeroom.** Inventory for small warehouses and back-of-house storage:
scan a bin label to see what's in it, search "where is X?" across every site, and see who
moved what, when.

Stack: **Flutter** (web PWA + Android) · **Supabase** (Postgres + RLS, Auth, Realtime, Storage).

## At a glance

- **The problem:** in a small shop or warehouse, people waste time hunting for parts across storerooms,
  and nobody can say who moved what or when.
- **What works today:**
  - Sites, areas and spots (shelves, racks, bins), each spot with a printable QR label.
  - Scan a label with a phone camera or the in-app scanner to see what's in that spot.
  - "Find" search across every site.
  - Add, remove, move and count stock, with an append-only history of who did what.
  - Four roles (Admin, Manager, User, Viewer) enforced in the database, not just the UI.
  - Several businesses on one install, kept apart by row-level security.
  - Live updates when another device changes stock.
- **Status:** Phase 1 of the roadmap below is built, with 77 database tests and an end-to-end UI test.
  It runs locally. The deploy steps are written, but this repo doesn't show whether it's live.
- **What it shows:** multi-tenant Postgres design with row-level security, permissions and audit
  rules kept in the database, pgTAP security tests (including cross-tenant attack cases),
  a cross-platform Flutter app (web PWA and Android), and browser security headers.
- **Next:** low-stock alerts, CSV import and export, product barcodes, then an offline queue
  for warehouse dead zones (see Roadmap).

## Screenshots

<p>
  <img src="docs/screenshots/find.png" width="250" alt="Find: every item with where it sits and how many">
  <img src="docs/screenshots/places.png" width="250" alt="Places: the sites of one business">
  <img src="docs/screenshots/activity.png" width="250" alt="Activity: the append-only history of stock changes">
</p>

Find, Places and Activity on a phone-sized screen. The business, items and account are made-up
demo data on a local Supabase stack.

## How it's organized

```
org   B1  a customer business (sets its own words for areas/spots, e.g. Aisle/Shelf)
 └─ site   S1  a building: Main Shop, Warehouse
     └─ area   A1  part of a site: aisle, room, walk-in, cage   (holds NO stock)
         └─ spot   P1  where stock sits: shelf, rack, bin        (QR label each)
item  I1  the catalogue (name, SKU, unit, photo, reorder point)
stock     item × spot × qty                      (read-only to clients)
movement  M1  append-only history: add / remove / move / count, who + when
```

**IDs are short and typed by hand:** the letter says what it is and the number never repeats.
`select * from stock where spot_id = 'P4';` · `select * from spot where area_id = 'A1';`
Login user IDs (`member.user_id`, `movement.actor_id`) stay Supabase UUIDs.
Numbers can have gaps: deleted rows and test runs use numbers up.

**Plain-text names beside every ID:** `area.full_path`, `spot.full_path`, `stock.item_name` / `spot_path`,
`movement.item_name` / `from_path` / `to_path`. Triggers keep them current on rename, and history keeps its
text even after the item or spot is deleted.

**Roles** (per business; enforced in the database, the app just hides what you can't do):

| Action | Admin | Manager | User | Viewer |
|---|:-:|:-:|:-:|:-:|
| See inventory, Find, history, scan labels | ✅ | ✅ | ✅ | ✅ |
| Record add / remove / move stock, print labels | ✅ | ✅ | ✅ | ❌ |
| Count correction | ✅ | ✅ | ✅ note required | ❌ |
| Create / edit items, item photos | ✅ | ✅ | ✅ | ❌ |
| Delete / archive items | ✅ | ✅ | ❌ | ❌ |
| Create / rename / delete sites, areas, spots | ✅ | ✅ | ❌ | ❌ |
| Storage names, business name | ✅ | ✅ | ❌ | ❌ |
| Add / remove Users and Viewers | ✅ | ✅ | ❌ | ❌ |
| Add / remove / change Managers and Admins | ✅ | ❌ | ❌ | ❌ |
| Delete the business | ✅ | ❌ | ❌ | ❌ |
| Edit or delete history | ❌ | ❌ | ❌ | ❌ |

The last Admin can't be removed or demoted.

**Editing:** every row (sites, areas, spots, items, team members) has a ⋮ menu with only the actions
the signed-in role allows; Viewers get no menu. The same menu sits in the app bar of each detail page.
History rows have no menu (append-only). Deleting something that still holds stock is refused with a clear message.

**Organization info & contacts:** admins edit the business's address, phone, email, website and main
contact (☰ → Organization info) plus private admin notes. Everyone sees the shared parts on ☰ → Contacts,
together with each site's manager and phone (set per site), with tap-to-call/email. Admin notes live in
`org_private` and are invisible to managers, users and viewers. Anyone in 2+ businesses gets one shared
page in the ☰ menu: "Manage organizations" if they administer any of them, otherwise "Switch organization".
Every card has Open; Edit info / Delete (type-the-name confirmation) only on cards where they're Admin.

**Button rule:** the yellow floating button is only for the main stock action (Record / Put item here).
Creating something in a list is always the yellow circle **+** in that list's header.

**Look:** `lib/theme.dart` is a high-contrast "warehouse" theme: navy chrome, safety-yellow primary actions,
white cards on grey, large bold type and tap targets, colour-coded history (green add, red remove, blue move,
amber count), plus a matching dark mode.

**Creating businesses is vendor-only.** Platform admins (rows in `platform_admin`) create businesses and name each one's first Admin
(app: setup screen, or menu → New business). Add a vendor account as the DB owner:

```sql
insert into public.platform_admin (user_id, note)
  select id, 'vendor' from auth.users where email = 'you@example.com';
```

Locally, `demo@madmanager.test` (you) and `e2e@madmanager.test` (the UI test) are platform admins.

See **SECURITY.md** for the full security overview and audit.

**Security model** (details in `supabase/migrations/20261126000000_v2_short_ids_areas_spots.sql`):
- Every table has row-level security, so users only see businesses they belong to.
- Composite `(org_id, id)` foreign keys stop any row in one business from pointing at another business's rows.
- Stock can **only** change through the `record_movement()` RPC, which writes the history row in the same transaction.
  It takes spot IDs only, so stock can't be put in an area.
- Views use `security_invoker`, so the caller's RLS applies to them too.
- Supabase grants EXECUTE on new functions to `authenticated` by default. The migration revokes that and grants back only
  the client RPCs and permission helpers; `purge_org` and trigger functions are DB-owner only.
- Admins (or the vendor) delete a whole business with `delete_org()`.
- `supabase/tests/rls_test.sql` contains 77 pgTAP tests: every role's allowed and refused actions, plus cross-tenant attack cases. Run them after **every** schema change.

## Run it locally

Requires the Docker daemon, the Supabase CLI and Flutter (`~/development/flutter`).

```bash
cd ~/Projects/AppDev/MadManager
supabase start          # ports 553xx (shifted so it can run beside CanWeTalk's 543xx stack)
supabase status         # copy the "Publishable key"
supabase migration up   # apply new migrations, KEEPING your data (db reset wipes it)
supabase test db        # 77 RLS/role/integrity tests should PASS (runs in a rolled-back transaction)

flutter run -d chrome --web-port 8080 \
  --dart-define=SUPABASE_URL=http://127.0.0.1:55321 \
  --dart-define=SUPABASE_KEY=sb_publishable_...
```

- Studio (DB browser): http://127.0.0.1:55323
- Mailpit (catches sign-up emails): http://127.0.0.1:55324
- Schema change: add a new file in `supabase/migrations/` → `supabase migration up`.

**Formatting and linting** (run both before calling a change done; the code style rules are in `CLAUDE.md`):

```bash
dart format .        # page width 100, set in analysis_options.yaml
flutter analyze
```

**End-to-end UI test** (drives the real app on the Linux desktop target against the local stack).
It uses two fixed accounts (`e2e@` admin, `e2e-staff@` for Viewer/User checks) and deletes its business before and after each run,
so it leaves no data behind. Add `--dart-define=SHOTS_DIR=$PWD/screenshots` to save phone-size screenshots of the key screens:

```bash
flutter test integration_test -d linux --dart-define=SUPABASE_KEY=sb_publishable_...
```

**Gotcha:** write reloads as `setState(() { future = load(); });`. The arrow form
`setState(() => future = load())` returns the Future, which debug mode rejects, so the screen silently stops refreshing.

**Testing on a phone:** the camera only works over HTTPS. Build with `flutter build web`, host the
build (see below), or tunnel it, e.g. `tailscale serve`.

## First-use flow (what to do at the shop)

1. The vendor creates the business and names its Admin (who signs up first).
2. Menu → **Storage names**: set what you call areas and spots (default Area/Spot; e.g. Aisle/Shelf).
3. **Places** → add sites (Main Shop, Warehouse) → add areas → open each one → add its spots.
4. Site page → 🖨 prints a sheet of QR labels for every spot. Stick them on.
5. **Items** → add the catalogue. **Record → Add** → item → area → spot → qty puts stock in a spot.
6. Anyone can then scan a label (phone camera or the in-app scanner) to see what's there,
   or search on **Find**.
7. **Team** → add coworkers by email after they sign up (staff or admin).

## Deploy (when ready)

1. Create a Supabase project, then `supabase link --project-ref <ref>` and `supabase db push`.
2. Turn on email confirmation in Auth settings.
3. `flutter build web --release --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_KEY=sb_publishable_... --dart-define=APP_URL=https://<your-domain>`
4. Host `build/web/` on any static host (Cloudflare Pages, Netlify).
5. `APP_URL` is baked into the printed QR labels. **Fix the domain before printing labels.**

Only ever ship the **publishable** key. The secret/service-role key bypasses RLS.

## Roadmap

- **Phase 1 (this scaffold):** multi-tenant schema + RLS, sites/nested locations, items with photos,
  add/remove/move/count with an audit log, search, QR scan, label sheets, team, live updates.
- **Phase 2:** low-stock list and alerts, CSV import/export, edit/archive items and locations,
  invites for people without an account, item barcodes (scan a product, not just a bin).
- **Phase 3:** offline queue for warehouse dead zones, check-out/check-in (who has the ladder),
  reports, billing per org.
