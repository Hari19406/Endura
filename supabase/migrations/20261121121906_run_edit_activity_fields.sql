-- Edit Activity: per-run description, private notes, visibility and feed mute.
--  * runs.description     public text under the title (readable with the run)
--  * run_telemetry.private_notes   owner-only (that table is owner-only)
--  * runs.visibility      'everyone' (default — the old behaviour: the
--                         athlete's profile privacy decides), 'followers'
--                         (accepted followers only), 'only_me'
--  * runs.hide_from_feed  kept out of followers' feeds; still on the profile
-- Visibility is enforced here, in RLS, for the run and everything hanging off
-- it (photos + their files, comments, reactions) — not by the app.

alter table public.runs
  add column if not exists description    text,
  add column if not exists visibility     text    not null default 'everyone',
  add column if not exists hide_from_feed boolean not null default false;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'runs_visibility_check'
  ) then
    alter table public.runs
      add constraint runs_visibility_check
      check (visibility in ('everyone', 'followers', 'only_me'));
  end if;
  if not exists (
    select 1 from pg_constraint where conname = 'runs_description_length'
  ) then
    alter table public.runs
      add constraint runs_description_length
      check (description is null or char_length(description) <= 2000);
  end if;
end $$;

alter table public.run_telemetry
  add column if not exists private_notes text;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'run_telemetry_notes_length'
  ) then
    alter table public.run_telemetry
      add constraint run_telemetry_notes_length
      check (private_notes is null or char_length(private_notes) <= 2000);
  end if;
end $$;

-- ── Visibility helpers ───────────────────────────────────────────────────────
-- True when the signed-in user may see a run owned by [owner] with [vis].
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
    or (vis = 'followers' and exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = owner
        and f.status = 'accepted'
    ))
  );
$$;

-- The same check by run id, for tables that hang off a run.
create or replace function public.can_view_run_id(p_run_id bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select public.can_view_run(r.user_id, r.visibility)
       from public.runs r where r.id = p_run_id),
    false
  );
$$;

revoke all on function public.can_view_run(uuid, text) from public, anon;
revoke all on function public.can_view_run_id(bigint) from public, anon;
grant execute on function public.can_view_run(uuid, text) to authenticated;
grant execute on function public.can_view_run_id(bigint) to authenticated;

-- ── runs ─────────────────────────────────────────────────────────────────────
drop policy if exists "Visible athletes' runs are readable" on public.runs;
drop policy if exists "Visible runs are readable" on public.runs;
create policy "Visible runs are readable" on public.runs
  for select to authenticated
  using (public.can_view_run(user_id, visibility));

create index if not exists runs_user_feed_idx
  on public.runs (user_id, date desc) where not hide_from_feed;

-- ── reactions / comments ─────────────────────────────────────────────────────
drop policy if exists "Reactions readable to run viewers" on public.activity_reactions;
create policy "Reactions readable to run viewers" on public.activity_reactions
  for select to authenticated
  using (public.can_view_run_id(run_id));

drop policy if exists "Users can react as themselves on visible runs" on public.activity_reactions;
create policy "Users can react as themselves on visible runs" on public.activity_reactions
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and public.can_view_run_id(run_id)
  );

drop policy if exists "Comments readable to run viewers" on public.activity_comments;
create policy "Comments readable to run viewers" on public.activity_comments
  for select to authenticated
  using (public.can_view_run_id(run_id));

drop policy if exists "Users can comment as themselves on visible runs" on public.activity_comments;
create policy "Users can comment as themselves on visible runs" on public.activity_comments
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and public.can_view_run_id(run_id)
  );

-- ── photos (rows + files) ────────────────────────────────────────────────────
drop policy if exists "run_photos readable to run viewers" on public.run_photos;
create policy "run_photos readable to run viewers" on public.run_photos
  for select to authenticated
  using (public.can_view_run_id(run_id));

-- Files live at {owner uid}/{run id}/...; both segments are checked before
-- the casts so a stray folder anywhere in storage can't raise.
drop policy if exists "run-photos readable to run viewers" on storage.objects;
create policy "run-photos readable to run viewers" on storage.objects
  for select to authenticated
  using (
    case
      when bucket_id = 'run-photos'
       and (storage.foldername(name))[1]
           ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       and (storage.foldername(name))[2] ~ '^[0-9]{1,18}$'
      then public.can_view_run_id(((storage.foldername(name))[2])::bigint)
       and public.can_view_athlete(((storage.foldername(name))[1])::uuid)
      else false
    end
  );
