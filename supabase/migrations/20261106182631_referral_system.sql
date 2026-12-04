-- Referral programme: one single-use code per friend.
--
--   Friend   30 days of Endura Pro as soon as they redeem a code on a new,
--            verified account.
--   Referrer 30 days of Endura Pro, 14 days after the friend's first real
--            payment, unless that payment is refunded first.
--
-- Clients have NO direct table access. They reach three functions only:
-- generate_referral_code, redeem_referral_code and get_my_referrals, all of
-- which take the user from the JWT and never trust a client-supplied identity.
--
-- Rewards are an outbox: a row in referral_rewards is the promise, and the
-- process-referral-rewards Edge Function delivers it to RevenueCat with retries,
-- so a RevenueCat outage can never corrupt a referral.
--
-- Secrets (Vault, never in this file; see docs/referrals.md):
--   referral_worker_secret  shared with the Edge Function
--   referral_email_pepper   keys the email hashes in referral_identity_ledger
-- Until referral_email_pepper exists, redemption fails closed.

create extension if not exists pgcrypto with schema extensions;
create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron;

-- ── Tables ──────────────────────────────────────────────────────────────────

-- Single-row settings. Change with a plain UPDATE from the dashboard.
create table if not exists public.referral_config (
  id                       boolean primary key default true check (id),
  enabled                  boolean not null default true,
  reward_days              integer not null default 30 check (reward_days > 0),
  yearly_redemption_limit  integer not null default 20 check (yearly_redemption_limit >= 0),
  code_expiry_days         integer not null default 30 check (code_expiry_days > 0),
  max_active_codes         integer not null default 10 check (max_active_codes > 0),
  max_account_age_days     integer not null default 14 check (max_account_age_days > 0),
  failed_attempt_limit     integer not null default 5 check (failed_attempt_limit > 0),
  failed_attempt_window_minutes integer not null default 60 check (failed_attempt_window_minutes > 0),
  referrer_hold_days       integer not null default 14 check (referrer_hold_days >= 0),
  burst_flag_threshold     integer not null default 5 check (burst_flag_threshold > 0),
  max_grant_attempts       integer not null default 10 check (max_grant_attempts > 0),
  -- Differs per environment, so staging can point at its own functions.
  functions_base_url       text not null default 'https://ijgycurltaznhcdoclhv.supabase.co/functions/v1',
  updated_at               timestamptz not null default now()
);

insert into public.referral_config (id) values (true) on conflict (id) do nothing;

create table if not exists public.referral_codes (
  id           uuid primary key default gen_random_uuid(),
  code         text not null unique check (code ~ '^END-[A-HJ-NP-Z2-9]{6}$'),
  -- Null once the referrer deletes their account; such a code can't be redeemed.
  referrer_id  uuid references auth.users (id) on delete set null,
  status       text not null default 'active'
               check (status in ('active', 'redeemed', 'expired', 'disabled')),
  created_at   timestamptz not null default now(),
  expires_at   timestamptz not null,
  redeemed_at  timestamptz
);

create index if not exists referral_codes_referrer_idx
  on public.referral_codes (referrer_id, created_at desc);
create index if not exists referral_codes_active_expiry_idx
  on public.referral_codes (expires_at) where status = 'active';

create table if not exists public.referral_redemptions (
  id                    uuid primary key default gen_random_uuid(),
  -- One code = one redemption; one account = one redemption.
  referral_code_id      uuid not null unique references public.referral_codes (id),
  referrer_id           uuid references auth.users (id) on delete set null,
  referred_user_id      uuid unique references auth.users (id) on delete set null,
  account_verified      boolean not null,
  qualification_status  text not null default 'awaiting_payment'
                        check (qualification_status in ('awaiting_payment', 'qualified', 'cancelled')),
  created_at            timestamptz not null default now(),
  first_paid_at         timestamptz,
  qualified_at          timestamptz,
  check (referrer_id is distinct from referred_user_id or referrer_id is null)
);

create index if not exists referral_redemptions_referrer_idx
  on public.referral_redemptions (referrer_id, created_at desc);

create table if not exists public.referral_rewards (
  id                      uuid primary key default gen_random_uuid(),
  user_id                 uuid references auth.users (id) on delete set null,
  referral_id             uuid not null references public.referral_redemptions (id),
  role                    text not null check (role in ('friend', 'referrer')),
  reward_days             integer not null check (reward_days > 0),
  reward_status           text not null default 'pending'
                          check (reward_status in ('pending', 'processing', 'granted', 'failed', 'cancelled')),
  revenuecat_customer_id  text not null,
  attempts                integer not null default 0,
  -- For a referrer this is the end of the refund hold.
  next_attempt_at         timestamptz not null default now(),
  processing_started_at   timestamptz,
  last_error              text,
  granted_at              timestamptz,
  -- Saved BEFORE calling RevenueCat. Retries reuse it, and RevenueCat ignores a
  -- grant within two hours of an existing one, which makes retries safe.
  expires_at              timestamptz,
  created_at              timestamptz not null default now(),
  -- The guard against double rewards: one per side of each referral.
  unique (referral_id, role)
);

create index if not exists referral_rewards_due_idx
  on public.referral_rewards (next_attempt_at) where reward_status = 'pending';
create index if not exists referral_rewards_user_idx
  on public.referral_rewards (user_id, created_at desc);

-- Keyed email hashes that outlive account deletion, so delete-and-re-register
-- can't claim a second friend reward. No user id, so it identifies nobody.
create table if not exists public.referral_identity_ledger (
  email_hash  text primary key,
  claimed_at  timestamptz not null default now()
);

-- RevenueCat delivers at least once; the event id makes processing idempotent.
create table if not exists public.referral_webhook_events (
  event_id     text primary key,
  event_type   text not null,
  received_at  timestamptz not null default now()
);

create table if not exists public.referral_redeem_attempts (
  user_id       uuid not null references auth.users (id) on delete cascade,
  attempted_at  timestamptz not null default now()
);

create index if not exists referral_redeem_attempts_user_idx
  on public.referral_redeem_attempts (user_id, attempted_at desc);

-- Admin review queue. status = 'blocked' also stops the user taking part.
create table if not exists public.referral_flags (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid references auth.users (id) on delete set null,
  referral_code_id  uuid references public.referral_codes (id),
  reason            text not null,
  details           jsonb not null default '{}'::jsonb,
  status            text not null default 'open'
                    check (status in ('open', 'resolved', 'blocked')),
  created_at        timestamptz not null default now()
);

create index if not exists referral_flags_user_status_idx
  on public.referral_flags (user_id, status);

-- ── No direct client access ─────────────────────────────────────────────────

alter table public.referral_config           enable row level security;
alter table public.referral_codes            enable row level security;
alter table public.referral_redemptions      enable row level security;
alter table public.referral_rewards          enable row level security;
alter table public.referral_identity_ledger  enable row level security;
alter table public.referral_webhook_events   enable row level security;
alter table public.referral_redeem_attempts  enable row level security;
alter table public.referral_flags            enable row level security;

revoke all on public.referral_config           from public, anon, authenticated;
revoke all on public.referral_codes            from public, anon, authenticated;
revoke all on public.referral_redemptions      from public, anon, authenticated;
revoke all on public.referral_rewards          from public, anon, authenticated;
revoke all on public.referral_identity_ledger  from public, anon, authenticated;
revoke all on public.referral_webhook_events   from public, anon, authenticated;
revoke all on public.referral_redeem_attempts  from public, anon, authenticated;
revoke all on public.referral_flags            from public, anon, authenticated;

-- ── Internal helpers ────────────────────────────────────────────────────────

-- Gmail ignores dots and +tags, so they don't make a new person.
create or replace function public.referral_normalize_email(p_email text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_email  text := lower(trim(coalesce(p_email, '')));
  v_local  text := split_part(split_part(v_email, '@', 1), '+', 1);
  v_domain text := split_part(v_email, '@', 2);
begin
  if v_domain in ('gmail.com', 'googlemail.com') then
    v_local  := replace(v_local, '.', '');
    v_domain := 'gmail.com';
  end if;
  return v_local || '@' || v_domain;
end;
$$;

-- 32 characters and 6 random bytes masked to 5 bits: uniform, about 1 billion
-- codes, and no 0/O or 1/I to misread.
create or replace function public.referral_new_code()
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_bytes    bytea := extensions.gen_random_bytes(6);
  v_code     text  := 'END-';
begin
  for i in 0..5 loop
    v_code := v_code || substr(v_alphabet, (get_byte(v_bytes, i) & 31) + 1, 1);
  end loop;
  return v_code;
end;
$$;

-- Accepts what people actually type: lowercase, spaces, no END- prefix.
create or replace function public.referral_normalize_code(p_code text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_clean text := regexp_replace(upper(coalesce(p_code, '')), '[^A-Z0-9]', '', 'g');
begin
  if length(v_clean) = 9 and left(v_clean, 3) = 'END' then
    v_clean := substr(v_clean, 4);
  end if;
  return 'END-' || v_clean;
end;
$$;

create or replace function public.referral_is_blocked(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.referral_flags
     where user_id = p_user_id and status = 'blocked'
  );
$$;

create or replace function public.referral_redemptions_this_year(p_referrer_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer
    from public.referral_redemptions
   where referrer_id = p_referrer_id
     and created_at >= date_trunc('year', now());
$$;

-- Asks the Edge Function to process due rewards. Never raises: a wake-up that
-- fails is picked up by the next cron tick, and must not undo a redemption.
create or replace function public.referral_wake_worker()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_secret text;
  v_base   text;
begin
  select functions_base_url into v_base from public.referral_config;
  select decrypted_secret into v_secret
    from vault.decrypted_secrets
   where name = 'referral_worker_secret'
   limit 1;
  if v_secret is null or v_base is null then
    return;
  end if;

  perform net.http_post(
    url     := v_base || '/process-referral-rewards',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-worker-secret', v_secret
    ),
    body    := '{}'::jsonb
  );
exception when others then
  raise warning 'referral_wake_worker: %', sqlerrm;
end;
$$;

-- ── Client functions ────────────────────────────────────────────────────────

create or replace function public.generate_referral_code()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := auth.uid();
  v_cfg       public.referral_config;
  v_confirmed timestamptz;
  v_active    integer;
  v_code      text;
  v_expires   timestamptz;
  v_inserted  boolean := false;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'reason', 'not_authenticated');
  end if;

  select * into v_cfg from public.referral_config;
  if not found or not v_cfg.enabled then
    return jsonb_build_object('ok', false, 'reason', 'program_disabled');
  end if;

  if public.referral_is_blocked(v_uid) then
    return jsonb_build_object('ok', false, 'reason', 'not_eligible');
  end if;

  select email_confirmed_at into v_confirmed from auth.users where id = v_uid;
  if v_confirmed is null then
    return jsonb_build_object('ok', false, 'reason', 'not_verified');
  end if;

  -- Serialises this referrer's limit checks (shared with redemption below).
  perform pg_advisory_xact_lock(hashtextextended('referral_referrer:' || v_uid::text, 0));

  update public.referral_codes
     set status = 'expired'
   where referrer_id = v_uid
     and status = 'active'
     and expires_at <= now();

  select count(*) into v_active
    from public.referral_codes
   where referrer_id = v_uid and status = 'active';
  if v_active >= v_cfg.max_active_codes then
    return jsonb_build_object(
      'ok', false,
      'reason', 'too_many_active_codes',
      'limit', v_cfg.max_active_codes
    );
  end if;

  if public.referral_redemptions_this_year(v_uid) >= v_cfg.yearly_redemption_limit then
    return jsonb_build_object(
      'ok', false,
      'reason', 'yearly_limit_reached',
      'limit', v_cfg.yearly_redemption_limit
    );
  end if;

  v_expires := now() + make_interval(days => v_cfg.code_expiry_days);

  -- A collision needs one in a billion luck; retry rather than fail.
  for attempt in 1..5 loop
    v_code := public.referral_new_code();
    insert into public.referral_codes (code, referrer_id, expires_at)
    values (v_code, v_uid, v_expires)
    on conflict (code) do nothing;
    if found then
      v_inserted := true;
      exit;
    end if;
  end loop;

  if not v_inserted then
    return jsonb_build_object('ok', false, 'reason', 'try_again');
  end if;

  return jsonb_build_object('ok', true, 'code', v_code, 'expires_at', v_expires);
end;
$$;

-- Returns {ok, reason} rather than raising, because a raise would roll back the
-- failed-attempt row the rate limit depends on.
create or replace function public.redeem_referral_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid         uuid := auth.uid();
  v_cfg         public.referral_config;
  v_code_text   text := public.referral_normalize_code(p_code);
  v_email       text;
  v_confirmed   timestamptz;
  v_created     timestamptz;
  v_prior_code  text;
  v_pepper      text;
  v_hash        text;
  v_code        public.referral_codes;
  v_failed      integer;
  v_redemption  uuid;
  v_recent      integer;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'reason', 'not_authenticated');
  end if;

  select * into v_cfg from public.referral_config;
  if not found or not v_cfg.enabled then
    return jsonb_build_object('ok', false, 'reason', 'program_disabled');
  end if;

  if public.referral_is_blocked(v_uid) then
    return jsonb_build_object('ok', false, 'reason', 'not_eligible');
  end if;

  -- One redemption at a time per account.
  perform pg_advisory_xact_lock(hashtextextended('referral_redeemer:' || v_uid::text, 0));

  -- Retrying after a dropped connection is success, not an error.
  select c.code into v_prior_code
    from public.referral_redemptions r
    join public.referral_codes c on c.id = r.referral_code_id
   where r.referred_user_id = v_uid;
  if found then
    if v_prior_code = v_code_text then
      return jsonb_build_object(
        'ok', true,
        'already_redeemed', true,
        'reward_days', v_cfg.reward_days
      );
    end if;
    return jsonb_build_object('ok', false, 'reason', 'already_referred');
  end if;

  select count(*) into v_failed
    from public.referral_redeem_attempts
   where user_id = v_uid
     and attempted_at > now() - make_interval(mins => v_cfg.failed_attempt_window_minutes);
  if v_failed >= v_cfg.failed_attempt_limit then
    return jsonb_build_object('ok', false, 'reason', 'too_many_attempts');
  end if;

  select email, email_confirmed_at, created_at
    into v_email, v_confirmed, v_created
    from auth.users
   where id = v_uid;

  if v_confirmed is null or v_email is null then
    return jsonb_build_object('ok', false, 'reason', 'not_verified');
  end if;

  if v_created < now() - make_interval(days => v_cfg.max_account_age_days) then
    return jsonb_build_object('ok', false, 'reason', 'account_not_eligible');
  end if;

  select decrypted_secret into v_pepper
    from vault.decrypted_secrets
   where name = 'referral_email_pepper'
   limit 1;
  if v_pepper is null then
    raise warning 'redeem_referral_code: referral_email_pepper is not configured';
    return jsonb_build_object('ok', false, 'reason', 'try_again');
  end if;

  v_hash := encode(
    extensions.hmac(public.referral_normalize_email(v_email), v_pepper, 'sha256'),
    'hex'
  );
  if exists (select 1 from public.referral_identity_ledger where email_hash = v_hash) then
    return jsonb_build_object('ok', false, 'reason', 'already_claimed');
  end if;

  -- The row lock is what makes two simultaneous redeemers safe: the second
  -- waits here, then sees status = 'redeemed'.
  select * into v_code
    from public.referral_codes
   where code = v_code_text
   for update;

  if not found or v_code.referrer_id is null or v_code.status = 'disabled' then
    insert into public.referral_redeem_attempts (user_id) values (v_uid);
    return jsonb_build_object('ok', false, 'reason', 'invalid_code');
  end if;

  if v_code.status = 'redeemed' then
    insert into public.referral_redeem_attempts (user_id) values (v_uid);
    return jsonb_build_object('ok', false, 'reason', 'already_used');
  end if;

  if v_code.status = 'expired' or v_code.expires_at <= now() then
    update public.referral_codes set status = 'expired' where id = v_code.id;
    insert into public.referral_redeem_attempts (user_id) values (v_uid);
    return jsonb_build_object('ok', false, 'reason', 'expired');
  end if;

  if v_code.referrer_id = v_uid then
    insert into public.referral_redeem_attempts (user_id) values (v_uid);
    return jsonb_build_object('ok', false, 'reason', 'own_code');
  end if;

  if public.referral_is_blocked(v_code.referrer_id) then
    insert into public.referral_redeem_attempts (user_id) values (v_uid);
    return jsonb_build_object('ok', false, 'reason', 'invalid_code');
  end if;

  -- Two new accounts can't refer each other.
  if exists (
    select 1 from public.referral_redemptions
     where referred_user_id = v_code.referrer_id and referrer_id = v_uid
  ) then
    return jsonb_build_object('ok', false, 'reason', 'not_eligible');
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('referral_referrer:' || v_code.referrer_id::text, 0)
  );
  if public.referral_redemptions_this_year(v_code.referrer_id) >= v_cfg.yearly_redemption_limit then
    return jsonb_build_object('ok', false, 'reason', 'code_unavailable');
  end if;

  update public.referral_codes
     set status = 'redeemed', redeemed_at = now()
   where id = v_code.id;

  insert into public.referral_redemptions (
    referral_code_id, referrer_id, referred_user_id, account_verified
  ) values (
    v_code.id, v_code.referrer_id, v_uid, true
  ) returning id into v_redemption;

  insert into public.referral_identity_ledger (email_hash) values (v_hash);

  insert into public.referral_rewards (
    user_id, referral_id, role, reward_days, revenuecat_customer_id
  ) values (
    v_uid, v_redemption, 'friend', v_cfg.reward_days, v_uid::text
  );

  select count(*) into v_recent
    from public.referral_redemptions
   where referrer_id = v_code.referrer_id
     and created_at > now() - interval '24 hours';
  if v_recent >= v_cfg.burst_flag_threshold
     and not exists (
       select 1 from public.referral_flags
        where user_id = v_code.referrer_id
          and reason = 'redemption_burst'
          and status = 'open'
     ) then
    insert into public.referral_flags (user_id, referral_code_id, reason, details)
    values (
      v_code.referrer_id,
      v_code.id,
      'redemption_burst',
      jsonb_build_object('redemptions_24h', v_recent)
    );
  end if;

  perform public.referral_wake_worker();

  return jsonb_build_object('ok', true, 'reward_days', v_cfg.reward_days);
exception
  -- A lost race (or two new accounts redeeming each other's codes) rolls back
  -- cleanly; the same request then gets a definite answer on retry.
  when unique_violation or deadlock_detected then
    return jsonb_build_object('ok', false, 'reason', 'try_again');
end;
$$;

-- Everything the Invite Friends screen shows. Never reveals who redeemed a code.
create or replace function public.get_my_referrals()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := auth.uid();
  v_cfg       public.referral_config;
  v_created   timestamptz;
  v_confirmed timestamptz;
  v_codes     jsonb;
  v_rewards   jsonb;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'reason', 'not_authenticated');
  end if;

  select * into v_cfg from public.referral_config;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'program_disabled');
  end if;

  select created_at, email_confirmed_at into v_created, v_confirmed
    from auth.users
   where id = v_uid;

  select coalesce(jsonb_agg(row_data order by created_at desc), '[]'::jsonb)
    into v_codes
    from (
      select
        c.created_at,
        jsonb_build_object(
          'code', c.code,
          'status', case
            when c.status = 'active' and c.expires_at <= now() then 'expired'
            else c.status
          end,
          'created_at', c.created_at,
          'expires_at', c.expires_at,
          'redeemed_at', c.redeemed_at,
          'friend_status', r.qualification_status,
          'reward_status', rw.reward_status,
          'reward_available_at', case
            when rw.reward_status in ('pending', 'processing') then rw.next_attempt_at
          end
        ) as row_data
      from public.referral_codes c
      left join public.referral_redemptions r on r.referral_code_id = c.id
      left join public.referral_rewards rw
        on rw.referral_id = r.id and rw.role = 'referrer'
      where c.referrer_id = v_uid
      order by c.created_at desc
      limit 100
    ) rows;

  select coalesce(jsonb_agg(row_data order by created_at desc), '[]'::jsonb)
    into v_rewards
    from (
      select
        created_at,
        jsonb_build_object(
          'role', role,
          'reward_days', reward_days,
          'reward_status', reward_status,
          'granted_at', granted_at,
          'expires_at', expires_at,
          'created_at', created_at
        ) as row_data
      from public.referral_rewards
      where user_id = v_uid
      order by created_at desc
      limit 100
    ) rows;

  return jsonb_build_object(
    'ok', true,
    'enabled', v_cfg.enabled,
    'reward_days', v_cfg.reward_days,
    'hold_days', v_cfg.referrer_hold_days,
    'code_expiry_days', v_cfg.code_expiry_days,
    'yearly_limit', v_cfg.yearly_redemption_limit,
    'used_this_year', public.referral_redemptions_this_year(v_uid),
    'max_active_codes', v_cfg.max_active_codes,
    'can_redeem', (
      v_cfg.enabled
      and v_confirmed is not null
      and v_created >= now() - make_interval(days => v_cfg.max_account_age_days)
      and not public.referral_is_blocked(v_uid)
      and not exists (
        select 1 from public.referral_redemptions where referred_user_id = v_uid
      )
    ),
    'successful_referrals', (
      select count(*) from public.referral_rewards
       where user_id = v_uid and role = 'referrer' and reward_status = 'granted'
    ),
    'days_earned', (
      select coalesce(sum(reward_days), 0) from public.referral_rewards
       where user_id = v_uid and reward_status = 'granted'
    ),
    'latest_granted_at', (
      select max(granted_at) from public.referral_rewards where user_id = v_uid
    ),
    'codes', v_codes,
    'rewards', v_rewards
  );
end;
$$;

-- ── Reward worker functions (service role only) ─────────────────────────────

-- Claims due rewards, at most one per user per claim: two grants for one user
-- running together would compute the same expiry, and RevenueCat would ignore
-- the second as a duplicate.
create or replace function public.referral_claim_due_rewards(p_limit integer default 25)
returns setof public.referral_rewards
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('referral_claim', 0));

  -- A worker that died mid-grant leaves a row stuck in processing.
  update public.referral_rewards
     set reward_status = 'pending', next_attempt_at = now()
   where reward_status = 'processing'
     and processing_started_at < now() - interval '5 minutes';

  return query
  update public.referral_rewards r
     set reward_status = 'processing',
         processing_started_at = now(),
         attempts = r.attempts + 1
   where r.id in (
     select due.id from (
       select distinct on (d.user_id) d.id, d.next_attempt_at
         from public.referral_rewards d
        where d.reward_status = 'pending'
          and d.next_attempt_at <= now()
          and d.user_id is not null
          and not public.referral_is_blocked(d.user_id)
          and not exists (
            select 1 from public.referral_rewards p
             where p.user_id = d.user_id and p.reward_status = 'processing'
          )
        order by d.user_id, d.next_attempt_at
     ) due
     order by due.next_attempt_at
     limit greatest(p_limit, 0)
   )
  returning r.*;
end;
$$;

-- Works out and saves the expiry BEFORE RevenueCat is called. A retry returns
-- the saved value unchanged, so a grant that succeeded but wasn't recorded can't
-- add a second 30 days.
create or replace function public.referral_prepare_reward(
  p_reward_id uuid,
  p_current_expiry timestamptz
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_reward public.referral_rewards;
  v_base   timestamptz;
  v_target timestamptz;
begin
  select * into v_reward
    from public.referral_rewards
   where id = p_reward_id
   for update;
  if not found then
    raise exception 'referral reward % not found', p_reward_id;
  end if;

  -- RevenueCat requires a future expiry, so only a target that has nearly
  -- passed (a retry much later) is worked out again.
  if v_reward.expires_at is not null
     and v_reward.expires_at > now() + interval '3 hours' then
    return v_reward.expires_at;
  end if;

  -- Starting from the latest of these never shortens paid access and makes
  -- several rewards stack instead of overlapping.
  select greatest(
    now(),
    p_current_expiry,
    (select max(o.expires_at)
       from public.referral_rewards o
      where o.user_id = v_reward.user_id
        and o.id <> v_reward.id
        and o.reward_status = 'granted')
  ) into v_base;

  v_target := v_base + make_interval(days => v_reward.reward_days);

  update public.referral_rewards set expires_at = v_target where id = p_reward_id;
  return v_target;
end;
$$;

create or replace function public.referral_mark_reward_granted(p_reward_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.referral_rewards
     set reward_status = 'granted',
         granted_at = now(),
         last_error = null,
         processing_started_at = null
   where id = p_reward_id;
$$;

-- Returns the new status. 'failed' waits for referral_admin_retry_failed_rewards.
create or replace function public.referral_mark_reward_error(
  p_reward_id uuid,
  p_error text,
  p_retryable boolean
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempts integer;
  v_max      integer;
  v_delays   constant integer[] := array[1, 5, 30, 120, 360, 720, 1440];
  v_minutes  integer;
  v_status   text;
begin
  select attempts into v_attempts from public.referral_rewards where id = p_reward_id;
  select max_grant_attempts into v_max from public.referral_config;

  if p_retryable and v_attempts < v_max then
    v_status  := 'pending';
    v_minutes := v_delays[least(greatest(v_attempts, 1), array_length(v_delays, 1))];
  else
    v_status  := 'failed';
    v_minutes := 0;
  end if;

  update public.referral_rewards
     set reward_status = v_status,
         next_attempt_at = now() + make_interval(mins => v_minutes),
         last_error = left(p_error, 500),
         processing_started_at = null
   where id = p_reward_id;

  return v_status;
end;
$$;

-- ── RevenueCat webhook functions (service role only) ────────────────────────

-- The friend's first real payment after redeeming creates the referrer's reward,
-- held until the refund window has passed. The event row shares this transaction,
-- so a failure here lets RevenueCat's retry start clean.
create or replace function public.referral_handle_payment(
  p_event_id text,
  p_event_type text,
  p_user_id uuid,
  p_paid_at timestamptz
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cfg        public.referral_config;
  v_redemption public.referral_redemptions;
begin
  insert into public.referral_webhook_events (event_id, event_type)
  values (p_event_id, p_event_type)
  on conflict (event_id) do nothing;
  if not found then
    return jsonb_build_object('qualified', false, 'reason', 'duplicate_event');
  end if;

  select * into v_redemption
    from public.referral_redemptions
   where referred_user_id = p_user_id
     and qualification_status = 'awaiting_payment'
   for update;
  if not found then
    return jsonb_build_object('qualified', false, 'reason', 'no_pending_redemption');
  end if;

  if p_paid_at < v_redemption.created_at then
    return jsonb_build_object('qualified', false, 'reason', 'paid_before_redemption');
  end if;

  select * into v_cfg from public.referral_config;

  update public.referral_redemptions
     set qualification_status = 'qualified',
         first_paid_at = p_paid_at,
         qualified_at = now()
   where id = v_redemption.id;

  if v_redemption.referrer_id is null then
    return jsonb_build_object('qualified', true, 'reason', 'referrer_deleted');
  end if;

  insert into public.referral_rewards (
    user_id, referral_id, role, reward_days, revenuecat_customer_id, next_attempt_at
  ) values (
    v_redemption.referrer_id,
    v_redemption.id,
    'referrer',
    v_cfg.reward_days,
    v_redemption.referrer_id::text,
    p_paid_at + make_interval(days => v_cfg.referrer_hold_days)
  )
  on conflict (referral_id, role) do nothing;

  return jsonb_build_object(
    'qualified', true,
    'referrer_id', v_redemption.referrer_id,
    'hold_days', v_cfg.referrer_hold_days
  );
end;
$$;

-- A refund during the hold cancels the referrer's reward. A reward already
-- granted stays: revoking would remove ALL of that user's promotional grants.
create or replace function public.referral_handle_refund(
  p_event_id text,
  p_event_type text,
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_redemption public.referral_redemptions;
  v_cancelled  integer;
begin
  insert into public.referral_webhook_events (event_id, event_type)
  values (p_event_id, p_event_type)
  on conflict (event_id) do nothing;
  if not found then
    return jsonb_build_object('cancelled', false, 'reason', 'duplicate_event');
  end if;

  select * into v_redemption
    from public.referral_redemptions
   where referred_user_id = p_user_id
     and qualification_status = 'qualified'
   for update;
  if not found then
    return jsonb_build_object('cancelled', false, 'reason', 'no_qualified_redemption');
  end if;

  update public.referral_rewards
     set reward_status = 'cancelled',
         last_error = 'friend_refunded',
         processing_started_at = null
   where referral_id = v_redemption.id
     and role = 'referrer'
     and reward_status in ('pending', 'failed');
  get diagnostics v_cancelled = row_count;

  if v_cancelled = 0 then
    return jsonb_build_object('cancelled', false, 'reason', 'reward_already_granted');
  end if;

  update public.referral_redemptions
     set qualification_status = 'cancelled'
   where id = v_redemption.id;

  return jsonb_build_object('cancelled', true);
end;
$$;

-- ── Scheduled upkeep ────────────────────────────────────────────────────────

create or replace function public.referral_cron_tick()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.referral_codes
     set status = 'expired'
   where status = 'active' and expires_at <= now();

  -- The account is gone, so there's no one to grant to.
  update public.referral_rewards
     set reward_status = 'cancelled', last_error = 'account_deleted'
   where user_id is null and reward_status in ('pending', 'failed');

  delete from public.referral_redeem_attempts
   where attempted_at < now() - interval '2 days';
  delete from public.referral_webhook_events
   where received_at < now() - interval '90 days';

  if exists (
    select 1 from public.referral_rewards
     where reward_status = 'pending' and next_attempt_at <= now()
  ) then
    perform public.referral_wake_worker();
  end if;
end;
$$;

select cron.schedule(
  'referral-rewards-tick',
  '*/5 * * * *',
  $$select public.referral_cron_tick();$$
);

-- ── Admin ───────────────────────────────────────────────────────────────────
-- For the dashboard SQL editor today and an admin screen later. Configure limits
-- and reward length with a plain UPDATE on referral_config.

create or replace function public.referral_admin_disable_code(p_code text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.referral_codes
     set status = 'disabled'
   where code = public.referral_normalize_code(p_code) and status = 'active';
  return found;
end;
$$;

-- Stops the user taking part: disables their active codes and cancels rewards
-- they haven't received yet.
create or replace function public.referral_admin_block_user(p_user_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.referral_flags (user_id, reason, status)
  values (p_user_id, coalesce(p_reason, 'admin_block'), 'blocked');

  update public.referral_codes
     set status = 'disabled'
   where referrer_id = p_user_id and status = 'active';

  update public.referral_rewards
     set reward_status = 'cancelled', last_error = 'user_blocked'
   where user_id = p_user_id and reward_status in ('pending', 'failed');
end;
$$;

create or replace function public.referral_admin_retry_failed_rewards()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.referral_rewards
     set reward_status = 'pending', attempts = 0, next_attempt_at = now()
   where reward_status = 'failed' and user_id is not null;
  get diagnostics v_count = row_count;
  if v_count > 0 then
    perform public.referral_wake_worker();
  end if;
  return v_count;
end;
$$;

create or replace view public.referral_admin_summary
with (security_invoker = true) as
select
  (select count(*) from public.referral_codes)                                         as codes_total,
  (select count(*) from public.referral_codes where status = 'active')                 as codes_active,
  (select count(*) from public.referral_redemptions)                                   as redemptions_total,
  (select count(*) from public.referral_redemptions
    where qualification_status = 'awaiting_payment')                                   as awaiting_payment,
  (select count(*) from public.referral_redemptions
    where qualification_status = 'qualified')                                          as qualified,
  (select count(*) from public.referral_rewards where reward_status = 'pending')       as rewards_pending,
  (select count(*) from public.referral_rewards where reward_status = 'failed')        as rewards_failed,
  (select coalesce(sum(reward_days), 0) from public.referral_rewards
    where reward_status = 'granted')                                                   as promo_days_granted,
  (select count(*) from public.referral_flags where status = 'open')                   as open_flags;

create or replace view public.referral_admin_failed_rewards
with (security_invoker = true) as
select id, user_id, referral_id, role, reward_days, attempts, last_error, next_attempt_at, created_at
  from public.referral_rewards
 where reward_status = 'failed'
 order by created_at desc;

revoke all on public.referral_admin_summary        from public, anon, authenticated;
revoke all on public.referral_admin_failed_rewards from public, anon, authenticated;

-- ── Function privileges ─────────────────────────────────────────────────────
-- Supabase grants EXECUTE on new functions to anon and authenticated by default,
-- so each one is locked down explicitly.

revoke all on function public.referral_normalize_email(text)               from public, anon, authenticated;
revoke all on function public.referral_new_code()                          from public, anon, authenticated;
revoke all on function public.referral_normalize_code(text)                from public, anon, authenticated;
revoke all on function public.referral_is_blocked(uuid)                    from public, anon, authenticated;
revoke all on function public.referral_redemptions_this_year(uuid)         from public, anon, authenticated;
revoke all on function public.referral_wake_worker()                       from public, anon, authenticated;
revoke all on function public.generate_referral_code()                     from public, anon;
revoke all on function public.redeem_referral_code(text)                   from public, anon;
revoke all on function public.get_my_referrals()                           from public, anon;
revoke all on function public.referral_claim_due_rewards(integer)          from public, anon, authenticated;
revoke all on function public.referral_prepare_reward(uuid, timestamptz)   from public, anon, authenticated;
revoke all on function public.referral_mark_reward_granted(uuid)           from public, anon, authenticated;
revoke all on function public.referral_mark_reward_error(uuid, text, boolean) from public, anon, authenticated;
revoke all on function public.referral_handle_payment(text, text, uuid, timestamptz) from public, anon, authenticated;
revoke all on function public.referral_handle_refund(text, text, uuid)     from public, anon, authenticated;
revoke all on function public.referral_cron_tick()                         from public, anon, authenticated;
revoke all on function public.referral_admin_disable_code(text)            from public, anon, authenticated;
revoke all on function public.referral_admin_block_user(uuid, text)        from public, anon, authenticated;
revoke all on function public.referral_admin_retry_failed_rewards()        from public, anon, authenticated;

grant execute on function public.generate_referral_code() to authenticated;
grant execute on function public.redeem_referral_code(text) to authenticated;
grant execute on function public.get_my_referrals() to authenticated;
grant execute on function public.referral_claim_due_rewards(integer) to service_role;
grant execute on function public.referral_prepare_reward(uuid, timestamptz) to service_role;
grant execute on function public.referral_mark_reward_granted(uuid) to service_role;
grant execute on function public.referral_mark_reward_error(uuid, text, boolean) to service_role;
grant execute on function public.referral_handle_payment(text, text, uuid, timestamptz) to service_role;
grant execute on function public.referral_handle_refund(text, text, uuid) to service_role;
