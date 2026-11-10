-- Activity photos (docs/activity_photos.md, Phase 1).
--
-- A run can carry up to 5 photos. Each photo is two JPEGs in the PRIVATE
-- `run-photos` bucket, made on the phone (EXIF/GPS already stripped):
--   {user_id}/{run_id}/{photo_id}.jpg     display rendition (<= 1600 px)
--   {user_id}/{run_id}/{photo_id}_t.jpg   thumbnail          (<= 480 px)
-- and one `run_photos` row. Rows and objects are readable exactly when the run
-- is (`can_view_athlete`), so private profiles / follow requests gate photos
-- too. Rows cascade with the run and the account; storage objects can't
-- cascade, so the app removes them before deleting a run.

-- ── Table ────────────────────────────────────────────────────────────────────

create table if not exists public.run_photos (
  id           uuid primary key,              -- client-generated: retries are idempotent
  run_id       bigint not null references public.runs (id) on delete cascade,
  user_id      uuid   not null references auth.users (id) on delete cascade,
  storage_path text   not null unique,
  thumb_path   text   not null unique,
  position     smallint not null default 0,   -- 0 = cover
  width        integer,
  height       integer,
  created_at   timestamptz not null default now()
);

create index if not exists run_photos_run_id_idx
  on public.run_photos (run_id, position);
create index if not exists run_photos_user_id_idx
  on public.run_photos (user_id);

alter table public.run_photos enable row level security;

drop policy if exists "run_photos readable to run viewers" on public.run_photos;
create policy "run_photos readable to run viewers" on public.run_photos
  for select to authenticated
  using (public.can_view_athlete(user_id));

-- Only on your own run, and only pointing at objects in that run's folder.
drop policy if exists "run_photos owner insert" on public.run_photos;
create policy "run_photos owner insert" on public.run_photos
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.runs r
      where r.id = run_id and r.user_id = (select auth.uid())
    )
    and storage_path like (select auth.uid())::text || '/' || run_id::text || '/%'
    and thumb_path   like (select auth.uid())::text || '/' || run_id::text || '/%'
  );

drop policy if exists "run_photos owner update" on public.run_photos;
create policy "run_photos owner update" on public.run_photos
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "run_photos owner delete" on public.run_photos;
create policy "run_photos owner delete" on public.run_photos
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- ── Cap: 5 photos per run ────────────────────────────────────────────────────
-- The advisory lock serialises concurrent inserts for one run so two uploads
-- racing can't both see "4" and land a sixth. BEFORE INSERT triggers also fire
-- for an upsert that turns into an update (the app retries with upsert), so an
-- id that already exists is let through — it isn't a new photo.

create or replace function public.enforce_run_photo_cap()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('run_photos:' || new.run_id::text, 0));
  if exists (select 1 from public.run_photos where id = new.id) then
    return new;
  end if;
  if (select count(*) from public.run_photos where run_id = new.run_id) >= 5 then
    raise exception 'run_photo_cap' using errcode = 'P0001',
      hint = 'A run can have at most 5 photos.';
  end if;
  return new;
end;
$$;

drop trigger if exists run_photos_cap on public.run_photos;
create trigger run_photos_cap
  before insert on public.run_photos
  for each row execute function public.enforce_run_photo_cap();

-- Only `position` (and the size fields) may change after insert. Moving a
-- row to another run would dodge the cap; repointing paths is never needed.
create or replace function public.run_photos_immutable_refs()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.run_id <> old.run_id
     or new.user_id <> old.user_id
     or new.storage_path <> old.storage_path
     or new.thumb_path <> old.thumb_path then
    raise exception 'run_photo_immutable' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

drop trigger if exists run_photos_immutable on public.run_photos;
create trigger run_photos_immutable
  before update on public.run_photos
  for each row execute function public.run_photos_immutable_refs();

-- ── Reorder ──────────────────────────────────────────────────────────────────
-- [p_ids] in display order (first = cover). Runs as the caller, so RLS limits
-- it to the caller's own photos; ids not on [p_run_id] are ignored.

create or replace function public.reorder_run_photos(p_run_id bigint, p_ids uuid[])
returns void
language sql
security invoker
set search_path = ''
as $$
  update public.run_photos p
     set position = (o.ord - 1)::smallint
    from unnest(p_ids) with ordinality as o(id, ord)
   where p.id = o.id
     and p.run_id = p_run_id
     and p.user_id = (select auth.uid());
$$;

revoke execute on function public.reorder_run_photos(bigint, uuid[]) from public, anon;
grant execute on function public.reorder_run_photos(bigint, uuid[]) to authenticated;

-- ── Storage bucket ───────────────────────────────────────────────────────────

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'run-photos', 'run-photos', false,
  1048576, -- 1 MB ceiling; the app targets ~300 KB display / ~45 KB thumb
  array['image/jpeg']
)
on conflict (id) do update
  set public             = excluded.public,
      file_size_limit    = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- The first path segment is the owner's uid (the insert policy enforces it).
-- The cast is still guarded: Postgres doesn't promise to test bucket_id first,
-- and this policy is evaluated for every bucket's rows — a non-uuid folder
-- elsewhere must not raise.
drop policy if exists "run-photos readable to run viewers" on storage.objects;
create policy "run-photos readable to run viewers" on storage.objects
  for select to authenticated
  using (
    case
      when bucket_id = 'run-photos'
       and (storage.foldername(name))[1]
           ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then public.can_view_athlete(((storage.foldername(name))[1])::uuid)
      else false
    end
  );

-- Own folder, and only under a run you own: {uid}/{your run id}/...
drop policy if exists "run-photos owner insert" on storage.objects;
create policy "run-photos owner insert" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'run-photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.runs r
      where r.id::text = (storage.foldername(name))[2]
        and r.user_id = (select auth.uid())
    )
  );

drop policy if exists "run-photos owner delete" on storage.objects;
create policy "run-photos owner delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'run-photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- No UPDATE policy: objects are immutable (a fresh uuid path per photo), so
-- cached copies never go stale.
