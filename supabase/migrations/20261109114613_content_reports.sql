-- Reports of user-generated content (docs/activity_photos.md, Phase 4).
-- App Store guideline 1.2 needs a way to flag objectionable content. One row
-- per (reporter, item); moderators review them in the dashboard (service
-- role) — athletes can file reports but never read anyone else's.
--
-- Covers run photos now and activity comments (the table is ready; the comment
-- UI is a follow-up).

create table if not exists public.content_reports (
  id              uuid primary key default gen_random_uuid(),
  reporter_id     uuid not null default auth.uid()
                    references auth.users (id) on delete cascade,
  target_type     text not null check (target_type in ('run_photo', 'comment')),
  target_id       uuid not null,
  -- Who posted the item. Filled by the trigger below, never by the client.
  target_owner_id uuid references auth.users (id) on delete set null,
  reason          text not null
                    check (reason in ('inappropriate', 'spam', 'harassment', 'other')),
  details         text check (details is null or char_length(details) <= 500),
  status          text not null default 'open'
                    check (status in ('open', 'reviewed', 'removed', 'dismissed')),
  created_at      timestamptz not null default now(),
  unique (reporter_id, target_type, target_id)
);

create index if not exists content_reports_open_idx
  on public.content_reports (created_at desc) where status = 'open';

alter table public.content_reports enable row level security;

-- Who owns a reportable item the reporter can actually see (null otherwise).
-- security definer: the reporter may not be able to read some columns, and the
-- owner id must come from the database, not the client.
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
  end;
$$;

revoke execute on function public.content_report_target_owner(text, uuid) from public, anon;
grant execute on function public.content_report_target_owner(text, uuid) to authenticated;

create or replace function public.content_reports_fill_owner()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.reporter_id := auth.uid();
  new.status := 'open';
  new.target_owner_id := public.content_report_target_owner(new.target_type, new.target_id);
  return new;
end;
$$;

drop trigger if exists content_reports_fill_owner on public.content_reports;
create trigger content_reports_fill_owner
  before insert on public.content_reports
  for each row execute function public.content_reports_fill_owner();

-- File a report only as yourself, only on an item you can see, and never on
-- your own content.
drop policy if exists "content_reports insert own" on public.content_reports;
create policy "content_reports insert own" on public.content_reports
  for insert to authenticated
  with check (
    reporter_id = (select auth.uid())
    and public.content_report_target_owner(target_type, target_id) is not null
    and public.content_report_target_owner(target_type, target_id) <> (select auth.uid())
  );

-- Your own reports only (lets the app know "already reported").
drop policy if exists "content_reports select own" on public.content_reports;
create policy "content_reports select own" on public.content_reports
  for select to authenticated
  using (reporter_id = (select auth.uid()));

-- No update/delete policies: reports are immutable for athletes.
