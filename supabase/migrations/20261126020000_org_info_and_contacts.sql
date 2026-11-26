-- Organization info + contacts.
--
--   org         address, phone, email, website, main contact (name/title/phone/email)
--               → readable by EVERY member (users need to know who to call), editable by ADMINS only.
--               Managers can still change the storage names (area/spot labels).
--   org_private notes for admins only (separate table so RLS can hide it from everyone else).
--   site        site manager name + phone → readable by every member (e.g. a viewer needs the
--               warehouse manager's number), editable by managers/admins like the rest of a site.

alter table public.org
  add column address       text check (length(address) <= 300),
  add column phone         text check (length(phone) <= 40),
  add column email         text check (length(email) <= 200),
  add column website       text check (length(website) <= 200),
  add column contact_name  text check (length(contact_name) <= 120),
  add column contact_title text check (length(contact_title) <= 120),
  add column contact_phone text check (length(contact_phone) <= 40),
  add column contact_email text check (length(contact_email) <= 200);

alter table public.site
  add column contact_name  text check (length(contact_name) <= 120),
  add column contact_phone text check (length(contact_phone) <= 40);

comment on column public.site.contact_name is 'Site manager / person to call about this site';

-- business info is admin-only; managers may still edit the storage labels on the same row
create function public.org_guard_info() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and not public.is_org_admin(new.id) and (
       new.name          is distinct from old.name
    or new.address       is distinct from old.address
    or new.phone         is distinct from old.phone
    or new.email         is distinct from old.email
    or new.website       is distinct from old.website
    or new.contact_name  is distinct from old.contact_name
    or new.contact_title is distinct from old.contact_title
    or new.contact_phone is distinct from old.contact_phone
    or new.contact_email is distinct from old.contact_email) then
    raise exception 'only admins can change the business information' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger org_guard_info before update on public.org
  for each row execute function public.org_guard_info();

create table public.org_private (
  org_id     text primary key references public.org(id) on delete cascade,
  notes      text check (length(notes) <= 5000),
  updated_at timestamptz not null default now()
);
comment on table public.org_private is 'Admin-only notes about a business. Invisible to managers, users and viewers.';
alter table public.org_private enable row level security;
create policy org_private_select on public.org_private for select to authenticated using (public.is_org_admin(org_id));
create policy org_private_insert on public.org_private for insert to authenticated with check (public.is_org_admin(org_id));
create policy org_private_update on public.org_private for update to authenticated
  using (public.is_org_admin(org_id)) with check (public.is_org_admin(org_id));

-- privileges (Supabase grants new tables/functions broadly by default)
revoke all on public.org_private from anon;
revoke execute on function public.org_guard_info() from anon, authenticated, public;
