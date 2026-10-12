-- Security: stop exposing owner-only profile columns (dob, gender, push_token,
-- vdot, plan/goal fields, …) to other users and to the anon key.
--
-- Before: "Public profiles are readable" let anyone — including anon — SELECT
-- every column of every is_public row. RLS filters rows, not columns, so the
-- only safe split is: base table = owner-only, public slice = a view.
--
--   * public.profiles         — SELECT own row only, authenticated only; anon
--                               loses all table privileges.
--   * public.public_profiles  — explicit allowlist of public columns, rows
--                               where is_public (plus the caller's own row).
--                               Runs as its owner (postgres, BYPASSRLS) so it
--                               can read other users' rows; security_barrier
--                               stops caller predicates leaking past the filter.
--                               SELECT granted to authenticated only.
--
-- Clients must read other athletes via public_profiles (social_service.dart).

-- ── Base table: owner-only reads, no anon access ────────────────────────────
drop policy if exists "Public profiles are readable" on public.profiles;
drop policy if exists "Users can read own profile" on public.profiles;

create policy "Users can read own profile"
  on public.profiles
  for select
  to authenticated
  using (auth.uid() = id);

revoke all on table public.profiles from anon;

-- ── Public slice ────────────────────────────────────────────────────────────
create or replace view public.public_profiles
  with (security_invoker = false, security_barrier = true)
as
select
  id,
  display_name,
  avatar_url,
  bio,
  city,
  country,
  is_public,
  is_pro,
  total_distance_meters,
  total_runs,
  total_moving_seconds,
  total_elevation_meters,
  best_5k_seconds,
  best_10k_seconds,
  best_half_marathon_seconds
from public.profiles
where is_public = true
   or id = auth.uid();

alter view public.public_profiles owner to postgres;

-- Default privileges in `public` grant ALL to anon/authenticated on new
-- relations; reset to read-only for signed-in users.
revoke all on table public.public_profiles from public, anon, authenticated;
grant select on table public.public_profiles to authenticated;

comment on view public.public_profiles is
  'Public athlete identity + aggregates. Read path for other users'' profiles; base profiles table is owner-only.';
