begin;

create or replace function public.abiweb_capture_first_sign_in()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.last_sign_in_at is null
     and new.last_sign_in_at is not null
     and new.raw_app_meta_data ->> 'abiweb_access' = 'restricted'
     and new.raw_app_meta_data ->> 'abiweb_first_sign_in_at' is null then
    new.raw_app_meta_data := new.raw_app_meta_data
      || jsonb_build_object('abiweb_first_sign_in_at', new.last_sign_in_at);
  end if;
  return new;
end;
$$;

revoke execute on function public.abiweb_capture_first_sign_in() from public, anon, authenticated;

drop trigger if exists abiweb_capture_first_sign_in on auth.users;
create trigger abiweb_capture_first_sign_in
before update of last_sign_in_at on auth.users
for each row execute function public.abiweb_capture_first_sign_in();

commit;
