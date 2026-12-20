begin;

create table if not exists public.abiweb_roles (
  id uuid primary key,
  modules text[] not null default '{}',
  updated_at timestamptz not null default now(),
  check (modules <@ array['finance','payout','service','risk','staff','attendance','mistakes']::text[])
);
alter table public.abiweb_roles enable row level security;
revoke all on public.abiweb_roles from public, anon, authenticated;
grant select, insert, update on public.abiweb_roles to service_role;

create or replace function public.abiweb_is_scoped()
returns boolean language sql stable set search_path = ''
as $$
  select coalesce(auth.jwt() -> 'app_metadata' ->> 'abiweb_access' = 'restricted', false);
$$;

create or replace function public.abiweb_my_access()
returns text[] language sql stable security definer set search_path = ''
as $$
  select case when public.abiweb_is_scoped() then coalesce(
    (select r.modules from public.abiweb_roles as r
     where r.id::text = auth.jwt() -> 'app_metadata' ->> 'abiweb_role_id'), array[]::text[]
  ) else null end;
$$;
revoke all on function public.abiweb_is_scoped() from public;
revoke all on function public.abiweb_my_access() from public;
grant execute on function public.abiweb_is_scoped() to anon, authenticated, service_role;
grant execute on function public.abiweb_my_access() to anon, authenticated, service_role;

do $$
declare
  target record;
begin
  for target in
    select * from (values
      ('finance_daily', 'finance'), ('finance_hourly', 'finance'),
      ('payout_daily', 'payout'), ('service_daily', 'service'),
      ('staff_master', 'staff'), ('staff_events', 'staff'), ('staff_attachments', 'staff'),
      ('staff_monthly_performance', 'staff')
    ) as tables(name, module)
  loop
    execute format('alter table public.%I enable row level security', target.name);
    execute format('drop policy if exists abiweb_read_gate on public.%I', target.name);
    execute format(
      'create policy abiweb_read_gate on public.%I as restrictive for select to anon, authenticated
       using (auth.uid() is not null and (not public.abiweb_is_scoped() or %L = any(public.abiweb_my_access())))',
      target.name, target.module);
    execute format('drop policy if exists abiweb_scoped_read on public.%I', target.name);
    execute format(
      'create policy abiweb_scoped_read on public.%I as permissive for select to authenticated
       using (public.abiweb_is_scoped() and %L = any(public.abiweb_my_access()))',
      target.name, target.module);
    execute format('drop policy if exists abiweb_insert_gate on public.%I', target.name);
    execute format(
      'create policy abiweb_insert_gate on public.%I as restrictive for insert to authenticated
       with check (not public.abiweb_is_scoped())', target.name);
    execute format('drop policy if exists abiweb_update_gate on public.%I', target.name);
    execute format(
      'create policy abiweb_update_gate on public.%I as restrictive for update to authenticated
       using (not public.abiweb_is_scoped()) with check (not public.abiweb_is_scoped())', target.name);
    execute format('drop policy if exists abiweb_delete_gate on public.%I', target.name);
    execute format(
      'create policy abiweb_delete_gate on public.%I as restrictive for delete to authenticated
       using (not public.abiweb_is_scoped())', target.name);
  end loop;
end
$$;

drop policy if exists abiweb_staff_media_gate on storage.objects;
create policy abiweb_staff_media_gate on storage.objects as restrictive for select to anon, authenticated
  using (bucket_id <> 'staff-media' or (auth.uid() is not null and
    (not public.abiweb_is_scoped() or 'staff' = any(public.abiweb_my_access()))));

drop policy if exists abiweb_staff_media_scoped_read on storage.objects;
create policy abiweb_staff_media_scoped_read on storage.objects for select to authenticated
  using (bucket_id = 'staff-media' and public.abiweb_is_scoped() and 'staff' = any(public.abiweb_my_access()));

drop policy if exists abiweb_staff_media_insert_gate on storage.objects;
create policy abiweb_staff_media_insert_gate on storage.objects as restrictive for insert to authenticated
  with check (bucket_id <> 'staff-media' or not public.abiweb_is_scoped());
drop policy if exists abiweb_staff_media_update_gate on storage.objects;
create policy abiweb_staff_media_update_gate on storage.objects as restrictive for update to authenticated
  using (bucket_id <> 'staff-media' or not public.abiweb_is_scoped())
  with check (bucket_id <> 'staff-media' or not public.abiweb_is_scoped());
drop policy if exists abiweb_staff_media_delete_gate on storage.objects;
create policy abiweb_staff_media_delete_gate on storage.objects as restrictive for delete to authenticated
  using (bucket_id <> 'staff-media' or not public.abiweb_is_scoped());

update storage.buckets set public = false where id = 'staff-media';

create or replace function public.abiweb_access_installed()
returns boolean language sql stable set search_path = ''
as $$select true$$;
revoke all on function public.abiweb_access_installed() from public, anon, authenticated;
grant execute on function public.abiweb_access_installed() to service_role;

commit;
