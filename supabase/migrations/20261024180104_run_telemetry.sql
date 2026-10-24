-- Full per-run telemetry (track samples, full splits, HR / cadence / GAP) so a
-- reinstall or new phone restores every chart, not just the run summary.
-- Private to the owner: the Feed keeps reading only the compact runs.splits.
-- One row per run, deleted with the run (and with the account).

create table if not exists public.run_telemetry (
  run_id           bigint primary key references public.runs(id) on delete cascade,
  user_id          uuid not null references auth.users(id) on delete cascade,
  track_samples    jsonb not null default '[]'::jsonb,
  splits           jsonb not null default '[]'::jsonb,
  avg_heart_rate   integer,
  peak_heart_rate  integer,
  avg_cadence      integer,
  peak_cadence     integer,
  gap_average_pace text,
  updated_at       timestamptz not null default now()
);

create index if not exists run_telemetry_user_id_idx
  on public.run_telemetry (user_id);

alter table public.run_telemetry enable row level security;

drop policy if exists "run_telemetry owner select" on public.run_telemetry;
create policy "run_telemetry owner select" on public.run_telemetry
  for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists "run_telemetry owner insert" on public.run_telemetry;
create policy "run_telemetry owner insert" on public.run_telemetry
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.runs r
      where r.id = run_id and r.user_id = (select auth.uid())
    )
  );

drop policy if exists "run_telemetry owner update" on public.run_telemetry;
create policy "run_telemetry owner update" on public.run_telemetry
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "run_telemetry owner delete" on public.run_telemetry;
create policy "run_telemetry owner delete" on public.run_telemetry
  for delete to authenticated using (user_id = (select auth.uid()));
