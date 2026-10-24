-- Athlete discovery Phase A — the follow graph is for signed-in users only.
--
-- Before: every `follows` policy was role `public`, so the anon key could read
-- the whole graph, and anon/authenticated held full table grants.
-- After:
--   * SELECT  — authenticated only. anon keeps the bare SELECT grant on
--               purpose: the runs / activity_comments / activity_reactions
--               policies run `exists (select … from follows …)` as the caller,
--               and an anon caller must see zero rows there, not a
--               "permission denied" error. With no anon policy, RLS returns
--               nothing.
--   * INSERT  — authenticated, only as yourself (follows_no_self still blocks
--               following yourself).
--   * DELETE  — authenticated, only your own edges.
--   * UPDATE / TRUNCATE — nobody (edges are immutable).
-- Idempotent: safe to re-run.

alter table public.follows enable row level security;

drop policy if exists "Follows are publicly readable" on public.follows;
drop policy if exists "Users can follow as themselves" on public.follows;
drop policy if exists "Users can unfollow as themselves" on public.follows;
drop policy if exists "Signed-in users can read follows" on public.follows;

create policy "Signed-in users can read follows"
  on public.follows
  for select
  to authenticated
  using (true);

create policy "Users can follow as themselves"
  on public.follows
  for insert
  to authenticated
  with check (auth.uid() is not null and auth.uid() = follower_id);

create policy "Users can unfollow as themselves"
  on public.follows
  for delete
  to authenticated
  using (auth.uid() = follower_id);

revoke all on table public.follows from anon;
grant select on table public.follows to anon;

revoke update, truncate, references, trigger on table public.follows
  from authenticated;
grant select, insert, delete on table public.follows to authenticated;

-- "Who do I follow" (suggestions exclusion + relationship lookups) is keyed on
-- follower_id — already the primary key's leading column; the reverse lookup
-- has follows_following_idx.
