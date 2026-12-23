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

alter table public.abiweb_roles drop constraint if exists abiweb_roles_modules_check;
alter table public.abiweb_roles add constraint abiweb_roles_modules_check check (modules <@ array['finance','payout','service','risk','staff','attendance','mistakes','sideDept-finance-1','sideDept-finance-2','sideDept-finance-3','sideDept-finance-4','sideDept-finance-5','sideDept-finance-6','sideDept-payout-2','sideDept-payout-3','sideDept-payout-4','sideDept-payout-5','sideDept-service-1','sideDept-service-2','sideDept-service-3','sideDept-service-4','sideDept-service-5','sideDept-risk-1','sideDept-risk-2','sideDept-risk-3','sideDept-risk-4','sideDept-risk-5','sideStaff-1','sideStaff-2','sideStaff-3','sideStaff-4','sideAttendance-offday','sideAttendance-onsite','sideAttendance-wfh','sideMistake-deduction','sideMistake-noDeduction','sideMistake-late']::text[]);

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
     where r.id::text = auth.jwt() -> 'app_metadata' ->> 'abiweb_role_id'
       and exists (select 1 from auth.users u where u.id = auth.uid()
                   and coalesce(u.banned_until, '-infinity'::timestamptz) <= now()
                   and u.deleted_at is null)), array[]::text[]
  ) else null end;
$$;
revoke all on function public.abiweb_is_scoped() from public;
revoke all on function public.abiweb_my_access() from public;
grant execute on function public.abiweb_is_scoped() to anon, authenticated, service_role;
grant execute on function public.abiweb_my_access() to anon, authenticated, service_role;

create or replace function public.abiweb_has_module(target_module text)
returns boolean language sql stable set search_path = ''
as $$
  select exists (select from unnest(public.abiweb_my_access()) as permission
    where target_module = case when permission in ('sideDept-finance-1','sideDept-finance-2','sideDept-finance-3','sideDept-finance-4','sideDept-finance-5','sideDept-finance-6') then 'finance' when permission in ('sideDept-payout-2','sideDept-payout-3','sideDept-payout-4','sideDept-payout-5') then 'payout' when permission in ('sideDept-service-1','sideDept-service-2','sideDept-service-3','sideDept-service-4','sideDept-service-5') then 'service' when permission in ('sideDept-risk-1','sideDept-risk-2','sideDept-risk-3','sideDept-risk-4','sideDept-risk-5') then 'risk' when permission in ('sideStaff-1','sideStaff-2','sideStaff-3','sideStaff-4') then 'staff' when permission in ('sideAttendance-offday','sideAttendance-onsite','sideAttendance-wfh') then 'attendance' when permission in ('sideMistake-deduction','sideMistake-noDeduction','sideMistake-late') then 'mistakes' else permission end);
$$;
revoke all on function public.abiweb_has_module(text) from public;
grant execute on function public.abiweb_has_module(text) to anon, authenticated, service_role;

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
       using (auth.uid() is not null and (not public.abiweb_is_scoped() or public.abiweb_has_module(%L)))',
      target.name, target.module);
    execute format('drop policy if exists abiweb_scoped_read on public.%I', target.name);
    execute format(
      'create policy abiweb_scoped_read on public.%I as permissive for select to authenticated
       using (public.abiweb_is_scoped() and public.abiweb_has_module(%L))',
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
    (not public.abiweb_is_scoped() or public.abiweb_has_module('staff'))));

drop policy if exists abiweb_staff_media_scoped_read on storage.objects;
create policy abiweb_staff_media_scoped_read on storage.objects for select to authenticated
  using (bucket_id = 'staff-media' and public.abiweb_is_scoped() and public.abiweb_has_module('staff'));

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

create or replace function public.abiweb_account_controls_installed()
returns boolean language sql stable set search_path = ''
as $$select true$$;
revoke all on function public.abiweb_account_controls_installed() from public, anon, authenticated;
grant execute on function public.abiweb_account_controls_installed() to service_role;

commit;
