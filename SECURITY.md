# MadManager — Security overview

Audience: IT / security reviewers. Last full audit: 2026-11-27.

## Architecture

| Layer | Technology | Notes |
|---|---|---|
| Client | Flutter web (PWA) + Android | Static files only; no server-side code of ours |
| API | Supabase (PostgREST + GoTrue auth + Realtime + Storage) | Managed; all requests carry the user's JWT |
| Database | PostgreSQL 17 | All business rules and access control live **in the database** |
| Hosting | Any static host (Cloudflare Pages / Netlify) + Supabase project | HTTPS only |

The client holds only the **publishable** Supabase key (designed to be public). The service-role key is never
shipped, committed, or needed by the app. Every read and write is authorized by the database itself, so a
modified client or direct API calls get exactly the same permissions as the app.

## Authentication

- Email + password via Supabase Auth (bcrypt hashes, short-lived JWTs (1 h), rotating refresh tokens).
- Password policy: **10+ characters, letters and digits** (server-enforced; client mirrors it).
- Changing a password requires a recent login (`secure_password_change = true`).
- Email confirmation: **must be ON in production** (off only on the local dev stack).
- Sign-in / sign-up rate limits: Supabase defaults (30 per 5 min per IP).

## Authorization (multi-tenant + roles)

- **Tenant isolation:** every row carries its business (`org_id`). Row-Level Security is enabled on **every**
  table; users only see businesses they are members of. Composite foreign keys `(org_id, id)` make it
  impossible for a row in one business to reference another business's rows, even via a bug in a function.
- **Roles per business:** Admin / Manager / User / Viewer (matrix in README). Enforced by RLS policies and
  three helper functions (`can_write`, `can_manage`, `is_org_admin`). The UI only hides what the DB refuses.
- **Business creation** is vendor-only (`platform_admin` table, rows added by the DB owner).
- **Stock and history** have no client write policies. The only way to change stock is the
  `record_movement()` function, which writes the history row in the same transaction. History is
  append-only for everyone, including admins.
- **Admin notes** live in a separate table (`org_private`) readable only by that business's admins.
- `SECURITY DEFINER` functions all pin `search_path = ''`. Supabase grants EXECUTE on new functions to
  `anon`/`authenticated` by default; migrations revoke that and grant back only the 12 client functions.
  Anonymous users can call no functions and read no tables or views. Views run as the caller (`security_invoker`).

## Data

- In transit: HTTPS/WSS only (HSTS header in `web/_headers`).
- At rest: Supabase-managed Postgres and Storage encryption.
- Personal data held: member emails, optional business/site contact names and phone numbers, who-did-what history.
- Photos: private bucket, per-business folders, signed URLs (1 h). Only JPEG/PNG/WebP, max 5 MB (server-enforced).
- Free-text fields have length limits (e.g. notes 500, descriptions 2000 chars).

## Browser hardening (`web/_headers`)

Content-Security-Policy (scripts only from self + Flutter's CDN, `frame-ancestors 'none'`, no plugins),
X-Frame-Options DENY, nosniff, strict referrer policy, Permissions-Policy (camera self only), HSTS.
Verified: the production build loads and runs under this CSP with no violations.

## Evidence

- **77 automated database tests** (`supabase test db`, pgTAP): every role's allowed and refused actions,
  cross-tenant attack attempts (read, write, reference, delete another business), history forgery,
  privilege of every function, size limits, storage limits.
- **52-check end-to-end UI test** on the real app, including signing in as Viewer and User to confirm what each can see.
- Supabase schema linter: no issues. Dart analyzer: no issues.
- Dependencies: 121 packages checked against the OSV vulnerability database: **0 known vulnerabilities**.
  All direct dependencies on their latest releases.
- Git history scanned: no secrets ever committed.

## Audit 2026-11-27: found and fixed

| # | Finding | Severity | Fix |
|---|---|---|---|
| 1 | Photo bucket accepted any file type/size (HTML/SVG upload → stored XSS on storage domain) | Medium | Bucket limited to JPEG/PNG/WebP ≤ 5 MB; verified an HTML upload is rejected |
| 2 | Unbounded free-text fields (notes, descriptions, codes…) | Low | Length CHECK constraints + tests |
| 3 | Weak password policy (6 chars) | Medium | 10+ chars with letters and digits; recent login to change password |
| 4 | Location id from the URL interpolated into a PostgREST filter string | Low (RLS still bounded it) | Strict id format check before use |
| 5 | Raw database error text shown to users (schema names) | Low | Generic messages; details only in debug logs |
| 6 | "Website" contact links accepted non-web URL schemes | Low | Only http(s) with a host are tappable |
| 7 | Android release manifest lacked INTERNET/CAMERA permissions | Functional | Declared |
| 8 | No HTTP security headers for hosting | Medium | `web/_headers` with CSP etc. |
| 9 | Unused dependency (`cupertino_icons`) | Hygiene | Removed |
| 10 | Draft migration once exposed `purge_org` to signed-in users | High (caught before release) | Default EXECUTE revoked; test guards it |

## Known limitations / before production

- [ ] Turn **email confirmation ON** in the hosted project; set Site URL / redirect URLs to the real domain.
- [ ] Replace `YOUR-PROJECT` in `web/_headers` with the hosted Supabase project ref.
- [ ] Enable **MFA** for admin accounts (Supabase supports TOTP; the app has no MFA screen yet).
- [ ] Choose a Supabase plan with **daily backups / point-in-time recovery**; pick the data region.
- [ ] Android: create a release signing key (currently the debug key) before distributing an APK.
- [ ] Shared warehouse devices: no idle auto-logout yet (sessions persist until sign-out).
- [ ] Session tokens are stored in browser storage (standard for SPAs; mitigated by the CSP).
- [ ] Managers adding a teammate learn whether an email has an account (minor account enumeration).
- [ ] IDs are short and sequential by design (for admins); they reveal approximate counts but grant no access.
- [ ] The vendor (platform admin) can create and delete businesses; it cannot read their data unless added as a member.
- [ ] Local `backups/` dumps contain account emails and password hashes: keep them off shared drives.
- [ ] Upgrade local tooling (Flutter SDK update available; Supabase CLI v2.121 → v3.x).
