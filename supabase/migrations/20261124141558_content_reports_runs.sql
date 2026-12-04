-- Let athletes report a whole run (feed activity), not just a photo or
-- comment. runs.id is a bigint while content_reports.target_id is a uuid, so a
-- run report carries its id in a new target_run_id column instead.
-- Idempotent: safe to re-run.

alter table public.content_reports
  add column if not exists target_run_id bigint;

alter table public.content_reports
  alter column target_id drop not null;

-- Allow the new 'run' target type.
alter table public.content_reports
  drop constraint if exists content_reports_target_type_check;
alter table public.content_reports
  add constraint content_reports_target_type_check
  check (target_type in ('run_photo', 'comment', 'run'));

-- Exactly one id per type: runs use target_run_id, everything else target_id.
alter table public.content_reports
  drop constraint if exists content_reports_target_id_shape;
alter table public.content_reports
  add constraint content_reports_target_id_shape
  check (
    (target_type = 'run' and target_run_id is not null and target_id is null)
    or (target_type <> 'run' and target_id is not null and target_run_id is null)
  );

-- One report per (reporter, run). The existing unique constraint ignores rows
-- whose target_id is null, so runs need their own.
create unique index if not exists content_reports_run_unique
  on public.content_reports (reporter_id, target_run_id)
  where target_type = 'run';

-- Owner of a run the reporter can see (null otherwise).
create or replace function public.content_report_run_owner(p_run_id bigint)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select r.user_id from public.runs r
  where r.id = p_run_id and public.can_view_athlete(r.user_id);
$$;

revoke execute on function public.content_report_run_owner(bigint) from public, anon;
grant execute on function public.content_report_run_owner(bigint) to authenticated;

create or replace function public.content_reports_fill_owner()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.reporter_id := auth.uid();
  new.status := 'open';
  if new.target_type = 'run' then
    new.target_owner_id := public.content_report_run_owner(new.target_run_id);
  else
    new.target_owner_id := public.content_report_target_owner(new.target_type, new.target_id);
  end if;
  return new;
end;
$$;

-- Same rules as before (only as yourself, only what you can see, never your
-- own content), now covering runs.
drop policy if exists "content_reports insert own" on public.content_reports;
create policy "content_reports insert own" on public.content_reports
  for insert to authenticated
  with check (
    reporter_id = (select auth.uid())
    and (
      (
        target_type = 'run'
        and public.content_report_run_owner(target_run_id) is not null
        and public.content_report_run_owner(target_run_id) <> (select auth.uid())
      )
      or (
        target_type <> 'run'
        and public.content_report_target_owner(target_type, target_id) is not null
        and public.content_report_target_owner(target_type, target_id) <> (select auth.uid())
      )
    )
  );
