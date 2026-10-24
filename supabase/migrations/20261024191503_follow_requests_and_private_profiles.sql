-- Instagram-style privacy.
--  * Every athlete is findable. A private athlete's profile shows only the
--    name, avatar, bio, follower/following/run counts to non-followers.
--  * Following a private athlete creates a PENDING request; the athlete
--    confirms (status -> accepted) or deletes it. Public athletes: instant.
--  * A public athlete's runs (and their reactions/comments) are visible to
--    every signed-in user; a private athlete's only to accepted followers.
--  * Going public auto-accepts pending requests.
-- The server decides every status — the app can't approve itself.

-- ── follows.status ───────────────────────────────────────────────────────────
alter table public.follows
  add column if not exists status text not null default 'accepted';

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'follows_status_check'
  ) then
    alter table public.follows
      add constraint follows_status_check
      check (status in ('pending', 'accepted'));
  end if;
end $$;

create index if not exists follows_following_status_idx
  on public.follows (following_id, status);

-- ── Visibility helpers (security definer: read past owner-only RLS) ─────────
create or replace function public.is_profile_public(target uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select p.is_public from public.profiles p where p.id = target),
    false
  );
$$;

-- True when the signed-in user may see [target]'s runs, stats and lists:
-- themselves, a public athlete, or one they're an accepted follower of.
create or replace function public.can_view_athlete(target uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null and (
    target = auth.uid()
    or public.is_profile_public(target)
    or exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = target
        and f.status = 'accepted'
    )
  );
$$;

-- Accepted follower / following counts for any athlete — shown even on a
-- locked private profile, where the follows rows themselves are hidden.
create or replace function public.follow_counts(target uuid)
returns table (followers bigint, following bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select
    (select count(*) from public.follows
      where following_id = target and status = 'accepted'),
    (select count(*) from public.follows
      where follower_id = target and status = 'accepted');
$$;

revoke all on function public.is_profile_public(uuid) from public, anon;
revoke all on function public.can_view_athlete(uuid) from public, anon;
revoke all on function public.follow_counts(uuid) from public, anon;
grant execute on function public.is_profile_public(uuid) to authenticated;
grant execute on function public.can_view_athlete(uuid) to authenticated;
grant execute on function public.follow_counts(uuid) to authenticated;

-- ── The server sets the status on insert ─────────────────────────────────────
create or replace function public.follows_set_status()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.status := case
    when public.is_profile_public(new.following_id) then 'accepted'
    else 'pending'
  end;
  return new;
end;
$$;

drop trigger if exists follows_set_status on public.follows;
create trigger follows_set_status
  before insert on public.follows
  for each row execute function public.follows_set_status();

-- An update may only confirm a request: no re-pointing the edge, no
-- downgrading an accepted follow.
create or replace function public.follows_guard_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.follower_id <> old.follower_id
     or new.following_id <> old.following_id
     or (old.status = 'accepted' and new.status <> 'accepted') then
    raise exception 'follows: only pending -> accepted is allowed';
  end if;
  return new;
end;
$$;

drop trigger if exists follows_guard_update on public.follows;
create trigger follows_guard_update
  before update on public.follows
  for each row execute function public.follows_guard_update();

-- ── follows policies ─────────────────────────────────────────────────────────
drop policy if exists "Signed-in users can read follows" on public.follows;
drop policy if exists "Follows readable when visible" on public.follows;
create policy "Follows readable when visible" on public.follows
  for select to authenticated
  using (
    follower_id = (select auth.uid())
    or following_id = (select auth.uid())
    or (
      status = 'accepted'
      and (
        public.can_view_athlete(follower_id)
        or public.can_view_athlete(following_id)
      )
    )
  );

drop policy if exists "Athletes confirm their follow requests" on public.follows;
create policy "Athletes confirm their follow requests" on public.follows
  for update to authenticated
  using (following_id = (select auth.uid()))
  with check (following_id = (select auth.uid()) and status = 'accepted');

-- Follower: unfollow / cancel a request. Followed athlete: delete a request /
-- remove a follower.
drop policy if exists "Users can unfollow as themselves" on public.follows;
drop policy if exists "Either side can remove a follow" on public.follows;
create policy "Either side can remove a follow" on public.follows
  for delete to authenticated
  using (
    follower_id = (select auth.uid())
    or following_id = (select auth.uid())
  );

-- ── Going public accepts pending requests ────────────────────────────────────
create or replace function public.accept_requests_on_public()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.is_public and not old.is_public then
    update public.follows
       set status = 'accepted'
     where following_id = new.id and status = 'pending';
  end if;
  return new;
end;
$$;

drop trigger if exists accept_requests_on_public on public.profiles;
create trigger accept_requests_on_public
  after update of is_public on public.profiles
  for each row execute function public.accept_requests_on_public();

-- ── public_profiles: every athlete, details only when visible ────────────────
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
where auth.uid() is not null;

alter view public.public_profiles owner to postgres;
revoke all on table public.public_profiles from public, anon, authenticated;
grant select on table public.public_profiles to authenticated;

-- ── runs, reactions, comments: public athletes or accepted followers ────────
drop policy if exists "Followers can read followed athletes' runs" on public.runs;
drop policy if exists "Visible athletes' runs are readable" on public.runs;
create policy "Visible athletes' runs are readable" on public.runs
  for select to authenticated
  using (public.can_view_athlete(user_id));

drop policy if exists "Reactions readable to run viewers" on public.activity_reactions;
create policy "Reactions readable to run viewers" on public.activity_reactions
  for select to authenticated
  using (exists (
    select 1 from public.runs r
    where r.id = activity_reactions.run_id
      and public.can_view_athlete(r.user_id)
  ));

drop policy if exists "Users can react as themselves on visible runs" on public.activity_reactions;
create policy "Users can react as themselves on visible runs" on public.activity_reactions
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.runs r
      where r.id = activity_reactions.run_id
        and public.can_view_athlete(r.user_id)
    )
  );

drop policy if exists "Comments readable to run viewers" on public.activity_comments;
create policy "Comments readable to run viewers" on public.activity_comments
  for select to authenticated
  using (exists (
    select 1 from public.runs r
    where r.id = activity_comments.run_id
      and public.can_view_athlete(r.user_id)
  ));

drop policy if exists "Users can comment as themselves on visible runs" on public.activity_comments;
create policy "Users can comment as themselves on visible runs" on public.activity_comments
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.runs r
      where r.id = activity_comments.run_id
        and public.can_view_athlete(r.user_id)
    )
  );

-- Gear follows the same rule (was: self or public only, so accepted followers
-- of a private athlete couldn't see it).
drop policy if exists "Shoes readable for self or public profiles" on public.shoes;
drop policy if exists "Shoes readable to athlete viewers" on public.shoes;
create policy "Shoes readable to athlete viewers" on public.shoes
  for select to authenticated
  using (public.can_view_athlete(user_id));

-- ── Push: request / new follower / request accepted ─────────────────────────
create or replace function public.notify_social_push()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret    text;
  v_type      text;
  v_actor     uuid;
  v_recipient uuid;
  v_run_id    bigint;
  v_comment   text;
begin
  if tg_table_name = 'follows' then
    if tg_op = 'UPDATE' then
      -- Only a confirmed request notifies (the requester).
      if not (old.status = 'pending' and new.status = 'accepted') then
        return new;
      end if;
      v_type      := 'follow_accept';
      v_actor     := new.following_id;
      v_recipient := new.follower_id;
    else
      v_type      := case when new.status = 'pending'
                       then 'follow_request' else 'follow' end;
      v_actor     := new.follower_id;
      v_recipient := new.following_id;
    end if;
  else
    v_actor  := new.user_id;
    v_run_id := new.run_id;
    select r.user_id into v_recipient from public.runs r where r.id = new.run_id;
    if tg_table_name = 'activity_reactions' then
      v_type := 'reaction';
    else
      v_type    := 'comment';
      v_comment := left(new.comment, 140);
    end if;
  end if;

  if v_recipient is null or v_recipient = v_actor then
    return new;
  end if;

  select decrypted_secret into v_secret
    from vault.decrypted_secrets
   where name = 'social_push_webhook_secret'
   limit 1;
  if v_secret is null then
    return new;
  end if;

  perform net.http_post(
    url     := 'https://ijgycurltaznhcdoclhv.supabase.co/functions/v1/send-social-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', v_secret
    ),
    body    := jsonb_build_object(
      'type', v_type,
      'actor_id', v_actor,
      'recipient_id', v_recipient,
      'run_id', v_run_id,
      'comment', v_comment
    )
  );
  return new;
exception when others then
  raise warning 'notify_social_push(%): %', tg_table_name, sqlerrm;
  return new;
end;
$$;

revoke all on function public.notify_social_push() from public, anon, authenticated;

drop trigger if exists social_push_on_follow_accept on public.follows;
create trigger social_push_on_follow_accept
  after update of status on public.follows
  for each row execute function public.notify_social_push();
