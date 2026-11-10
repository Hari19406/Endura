-- Weekly orphan sweep of the private `run-photos` bucket (Sundays 03:30 UTC).
-- Calls the sweep-run-photos Edge Function, which has verify_jwt = false and
-- authenticates the caller by the x-worker-secret header, so the secret must
-- exist in Vault (and as the function secret RUN_PHOTO_SWEEP_SECRET):
--
--   select vault.create_secret('<random value>', 'run_photo_sweep_secret');
--   supabase secrets set RUN_PHOTO_SWEEP_SECRET=<same value>
--
-- If the Vault secret is missing the job sends an empty header and the function
-- answers 401, so nothing is deleted.
--
-- STAGING: unschedule this job there, as docs/referrals.md says for
-- sync-races-aims-daily (it calls production's function):
--   select cron.unschedule('sweep-run-photos-weekly');
--
-- Idempotent: safe to re-run.

create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'sweep-run-photos-weekly') then
    perform cron.unschedule('sweep-run-photos-weekly');
  end if;
end
$$;

select cron.schedule(
  'sweep-run-photos-weekly',
  '30 3 * * 0',
  $$
  select net.http_post(
    url := 'https://ijgycurltaznhcdoclhv.supabase.co/functions/v1/sweep-run-photos',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-worker-secret', coalesce(
        (select decrypted_secret from vault.decrypted_secrets
          where name = 'run_photo_sweep_secret' limit 1),
        ''
      )
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 60000
  );
  $$
);
