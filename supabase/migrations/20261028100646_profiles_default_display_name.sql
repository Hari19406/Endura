-- Every profile gets a display name when one can be found, so athletes show
-- their real name (You tab, Feed, lists) and are findable in search, which
-- only lists named athletes. A name the athlete chose is never overwritten:
-- the default only fills an EMPTY display_name, from the sign-in provider's
-- full name (Google full_name / name), else first_name.

create or replace function public.profiles_default_display_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if nullif(btrim(new.display_name), '') is null then
    new.display_name := coalesce(
      (
        select nullif(btrim(coalesce(
          u.raw_user_meta_data ->> 'full_name',
          u.raw_user_meta_data ->> 'name'
        )), '')
        from auth.users u
        where u.id = new.id
      ),
      nullif(btrim(new.first_name), '')
    );
  end if;
  return new;
end;
$$;

revoke all on function public.profiles_default_display_name()
  from public, anon, authenticated;

drop trigger if exists profiles_default_display_name on public.profiles;
create trigger profiles_default_display_name
  before insert or update on public.profiles
  for each row execute function public.profiles_default_display_name();

-- Backfill: touching the empty rows runs the trigger above.
update public.profiles
   set display_name = null
 where nullif(btrim(display_name), '') is null;
