-- The locker pair (public.shoes.id) a run was done in; its distance counts
-- toward that pair's mileage. Nullable: older runs and runs with no shoe have
-- none. Mirrors local SQLite `runs.shoe_id` (DB v14).
--
-- No foreign key on purpose: shoes are created offline-first and may upload
-- after the run that references them, and a deleted pair should leave its
-- runs intact.

alter table public.runs
  add column if not exists shoe_id uuid;
