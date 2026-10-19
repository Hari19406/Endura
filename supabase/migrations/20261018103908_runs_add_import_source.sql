-- Where a run came from. All nullable: NULL source = recorded live by Endura
-- (every run before this migration). Imports from a watch via Health Connect /
-- Apple Health set:
--   * source       'health_connect' | 'apple_health'
--   * source_app   the app that wrote it ("Garmin Connect", "Samsung Health")
--   * external_id  the source record id; unique per athlete so the same watch
--                  run can never be uploaded twice (re-scan, reinstall, second
--                  phone).
-- Mirrors local SQLite runs.source / source_app / external_id (DB v15).

alter table public.runs
  add column if not exists source      text,
  add column if not exists source_app  text,
  add column if not exists external_id text;

create unique index if not exists runs_user_external_id_key
  on public.runs (user_id, external_id)
  where external_id is not null;
