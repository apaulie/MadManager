# MadManager

**Know what's in every storeroom.** Inventory for small warehouses and back-of-house storage:
scan a bin label to see what's in it, search "where is X?" across every site, and see who
moved what, when.

Stack: **Flutter** (web PWA + Android) · **Supabase** (Postgres + RLS, Auth, Realtime, Storage).

## How it's organized

```
Org (a customer business)
 └─ Site            Main Shop, Warehouse
     └─ Location    Aisle B → Shelf 3 → Bin B-03   (nests to any depth; each gets a QR label)
Item                the catalogue (name, SKU, unit, photo, reorder point)
Stock               item × location × qty         (read-only to clients)
Movement            append-only audit log: add / remove / move / count, who + when
```

**Security model** (details at the top of `supabase/migrations/20261125000000_init.sql`):
- Every table has row-level security, so users only see orgs they belong to.
- Composite `(org_id, id)` foreign keys stop any row in one org from pointing at another org's rows.
- Stock can **only** change through the `record_movement()` RPC, which writes the audit row in the same transaction.
- Views use `security_invoker`, so the caller's RLS applies to them too.
- `supabase/tests/rls_test.sql` contains 22 pgTAP tests, including cross-tenant attack cases. Run them after **every** schema change.

## Run it locally

Requires the Docker daemon, the Supabase CLI and Flutter (`~/development/flutter`).

```bash
cd ~/Projects/AppDev/MadManager
supabase start          # ports 553xx (shifted so it can run beside CanWeTalk's 543xx stack)
supabase status         # copy the "Publishable key"
supabase test db        # 22 RLS/integrity tests should PASS

flutter run -d chrome --web-port 8080 \
  --dart-define=SUPABASE_URL=http://127.0.0.1:55321 \
  --dart-define=SUPABASE_KEY=sb_publishable_...
```

- Studio (DB browser): http://127.0.0.1:55323
- Mailpit (catches sign-up emails): http://127.0.0.1:55324
- Schema change: add a new file in `supabase/migrations/`, then run `supabase db reset` (this wipes local data and re-applies everything).

**Testing on a phone:** the camera only works over HTTPS. Build with `flutter build web`, host the
build (see below), or tunnel it, e.g. `tailscale serve`.

## First-use flow (what to do at the shop)

1. Sign up → create the business ("Acme Catering").
2. **Places** → add sites (Main Shop, Warehouse) → add areas → add shelves/bins inside them.
3. Site page → 🖨 prints a sheet of QR labels for every spot. Stick them on.
4. **Items** → add the catalogue. **Record → Add** puts stock on a shelf.
5. Anyone can then scan a label (phone camera or the in-app scanner) to see what's there,
   or search on **Find**.
6. **Team** → add coworkers by email after they sign up (staff or admin).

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
