-- Block and report a person.
--  * blocks: one row = "blocker blocked blocked". Only the blocker can see,
--    add or remove their rows; the blocked athlete is never told.
--  * A block (either direction) removes both follow edges, stops new ones, and
--    hides each side's runs, photos, gear, comments and cheers from the other.
--  * The blocked athlete can no longer find the blocker's profile. The blocker
--    still sees the name and photo, so they can unblock.
--  * content_reports accepts target_type 'athlete' (target_id = their user id).
-- Enforced here in RLS, not by the app. Idempotent: safe to re-run.

create table if not exists public.blocks (
  blocker_id uuid not null default auth.uid()
               references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  constraint blocks_no_self check (blocker_id <> blocked_id)
);

create index if not exists blocks_blocked_idx on public.blocks (blocked_id);

alter table public.blocks enable row level security;

revoke all on table public.blocks from public, anon, authenticated;
grant select, insert, delete on table public.blocks to authenticated;

drop policy if exists "blocks select own" on public.blocks;
create policy "blocks select own" on public.blocks
  for select to authenticated
  using (blocker_id = (select auth.uid()));

drop policy if exists "blocks insert own" on public.blocks;
create policy "blocks insert own" on public.blocks
  for insert to authenticated
  with check (blocker_id = (select auth.uid()));

drop policy if exists "blocks delete own" on public.blocks;
create policy "blocks delete own" on public.blocks
  for delete to authenticated
  using (blocker_id = (select auth.uid()));

-- ── Is there a block between me and [other], either way? ─────────────────────
-- Only ever answers about the signed-in user, so it can't be used to probe
-- whether two other people have blocked each other.
create or replace function public.blocked_with(other uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.blocks b
    where (b.blocker_id = auth.uid() and b.blocked_id = other)
       or (b.blocker_id = other and b.blocked_id = auth.uid())
  );
$$;

revoke all on function public.blocked_with(uuid) from public, anon;
grant execute on function public.blocked_with(uuid) to authenticated;

-- ── Blocking removes the follow edges both ways ──────────────────────────────
create or replace function public.blocks_remove_follows()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.follows
   where (follower_id = new.blocker_id and following_id = new.blocked_id)
      or (follower_id = new.blocked_id and following_id = new.blocker_id);
  return new;
end;
$$;

revoke all on function public.blocks_remove_follows() from public, anon, authenticated;

drop trigger if exists blocks_remove_follows on public.blocks;
create trigger blocks_remove_follows
  after insert on public.blocks
  for each row execute function public.blocks_remove_follows();

-- ── Visibility: a block closes everything that hangs off these two ───────────
create or replace function public.can_view_athlete(target uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null and (
    target = auth.uid()
    or (
      not public.blocked_with(target)
      and (
        public.is_profile_public(target)
        or exists (
          select 1 from public.follows f
          where f.follower_id = auth.uid()
            and f.following_id = target
            and f.status = 'accepted'
        )
      )
    )
  );
$$;

create or replace function public.can_view_run(owner uuid, vis text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null and (
    owner = auth.uid()
    or (vis = 'everyone' and public.can_view_athlete(owner))
    or (vis = 'followers' and not public.blocked_with(owner) and exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = owner
        and f.status = 'accepted'
    ))
  );
$$;

-- ── Comments and cheers from a blocked person are hidden everywhere ──────────
drop policy if exists "Reactions readable to run viewers" on public.activity_reactions;
create policy "Reactions readable to run viewers" on public.activity_reactions
  for select to authenticated
  using (
    public.can_view_run_id(run_id)
    and not public.blocked_with(user_id)
  );

drop policy if exists "Comments readable to run viewers" on public.activity_comments;
create policy "Comments readable to run viewers" on public.activity_comments
  for select to authenticated
  using (
    public.can_view_run_id(run_id)
    and not public.blocked_with(user_id)
  );

-- ── Follows: no new edge across a block, and none shown involving one ────────
drop policy if exists "Users can follow as themselves" on public.follows;
create policy "Users can follow as themselves" on public.follows
  for insert to authenticated
  with check (
    follower_id = (select auth.uid())
    and not public.blocked_with(following_id)
  );

drop policy if exists "Follows readable when visible" on public.follows;
create policy "Follows readable when visible" on public.follows
  for select to authenticated
  using (
    not public.blocked_with(follower_id)
    and not public.blocked_with(following_id)
    and (
      follower_id = (select auth.uid())
      or following_id = (select auth.uid())
      or (
        status = 'accepted'
        and (
          public.can_view_athlete(follower_id)
          or public.can_view_athlete(following_id)
        )
      )
    )
  );

-- ── public_profiles: whoever blocked you is not findable ─────────────────────
create or replace view public.public_profiles
  with (security_invoker = false, security_barrier = true)
as
select
  p.id,
  p.display_name,
  p.avatar_url,
  p.bio,
  case when v.ok then p.city end                       as city,
  case when v.ok then p.country end                    as country,
  p.is_public,
  p.is_pro,
  case when v.ok then p.total_distance_meters end      as total_distance_meters,
  p.total_runs,
  case when v.ok then p.total_moving_seconds end       as total_moving_seconds,
  case when v.ok then p.total_elevation_meters end     as total_elevation_meters,
  case when v.ok then p.best_5k_seconds end            as best_5k_seconds,
  case when v.ok then p.best_10k_seconds end           as best_10k_seconds,
  case when v.ok then p.best_half_marathon_seconds end as best_half_marathon_seconds
from public.profiles p
cross join lateral (select public.can_view_athlete(p.id) as ok) v
where auth.uid() is not null
  and not exists (
    select 1 from public.blocks b
    where b.blocker_id = p.id and b.blocked_id = auth.uid()
  );

alter view public.public_profiles owner to postgres;
revoke all on table public.public_profiles from public, anon, authenticated;
grant select on table public.public_profiles to authenticated;

-- ── Reporting a person ───────────────────────────────────────────────────────
alter table public.content_reports
  drop constraint if exists content_reports_target_type_check;
alter table public.content_reports
  add constraint content_reports_target_type_check
  check (target_type in ('run_photo', 'comment', 'run', 'athlete'));

-- Same function as before plus 'athlete': the person is their own "owner", so
-- the existing insert policy already refuses reports on yourself.
create or replace function public.content_report_target_owner(
  p_type text,
  p_id uuid
)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select case p_type
    when 'run_photo' then (
      select p.user_id from public.run_photos p
      where p.id = p_id and public.can_view_athlete(p.user_id)
    )
    when 'comment' then (
      select c.user_id from public.activity_comments c
      join public.runs r on r.id = c.run_id
      where c.id = p_id and public.can_view_athlete(r.user_id)
    )
    when 'athlete' then (
      select pr.id from public.profiles pr where pr.id = p_id
    )
  end;
$$;
