-- STAGING ONLY. Never run this on production, and never move it into migrations/.
--
-- `profiles` and `runs` were created by hand on production before migrations
-- existed, so supabase/migrations can't build a database from empty. This creates
-- the columns no migration adds, copied from production's structure on 2026-11-07.
-- Run it on an empty project before `supabase db push`.

create table if not exists public.profiles (
  id                  uuid primary key references auth.users (id) on delete cascade,
  first_name          text,
  goal                text,
  goal_intent         text,
  experience_level    text,
  dob                 date,
  gender              text,
  baseline_weekly_km  numeric,
  long_run_day_index  integer,
  pace_distance       text,
  pace_hours          integer,
  pace_minutes        integer,
  pace_seconds        integer,
  plan_snooze_until   date,
  plan_start_date     date,
  plan_weeks          integer,
  push_token          text,
  race_date           date,
  runs_per_week       integer,
  theme_mode          text check (theme_mode = any (array['light', 'dark', 'system'])),
  training_days       integer[],
  updated_at          timestamptz default now(),
  use_metric          boolean default true,
  vdot_is_provisional boolean,
  vdot_score          integer
);

create table if not exists public.runs (
  id               bigint generated always as identity primary key,
  user_id          uuid not null references auth.users (id) on delete cascade,
  date             timestamptz not null,
  distance_km      double precision not null,
  average_pace     text not null,
  duration_seconds integer not null default 0,
  route_polyline   text default '',
  workout_type     text default 'easy',
  created_at       timestamptz default now(),
  cs_value_at_time double precision,
  rpe              integer
);

create index if not exists idx_profiles_id on public.profiles (id);
create unique index if not exists idx_runs_user_date on public.runs (user_id, date);
create index if not exists idx_runs_user_id on public.runs (user_id);

alter table public.profiles enable row level security;
alter table public.runs enable row level security;

-- Only the policies no migration creates.
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile" on public.profiles
  for insert with check (auth.uid() = id);
drop policy if exists "Users can update own profile" on public.profiles;
create policy "Users can update own profile" on public.profiles
  for update using (auth.uid() = id);
drop policy if exists "Users can delete own profile" on public.profiles;
create policy "Users can delete own profile" on public.profiles
  for delete using (auth.uid() = id);

drop policy if exists "Users can select own runs" on public.runs;
create policy "Users can select own runs" on public.runs
  for select using (auth.uid() = user_id);
drop policy if exists "Users can insert own runs" on public.runs;
create policy "Users can insert own runs" on public.runs
  for insert with check (auth.uid() = user_id);
drop policy if exists "Users can update own runs" on public.runs;
create policy "Users can update own runs" on public.runs
  for update using (auth.uid() = user_id);
drop policy if exists "Users can delete own runs" on public.runs;
create policy "Users can delete own runs" on public.runs
  for delete using (auth.uid() = user_id);
