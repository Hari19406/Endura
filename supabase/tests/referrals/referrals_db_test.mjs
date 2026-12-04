// Runs the referral migration against a throwaway local Postgres and exercises
// it the way the app and the worker do, including truly concurrent redemptions.
// No Docker and no Supabase project needed; it touches nothing remote.
//
//   cd supabase/tests/referrals && npm install && npm test
//
// Exits non-zero if any step fails.
//
// Supabase-only pieces (auth, vault, pg_net, pg_cron) are small stubs below, so
// this proves the SQL logic and privileges, not the hosted services around them.

import nodeAssert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";

import EmbeddedPostgres from "embedded-postgres";
import pg from "pg";

const assert = (value, message) => nodeAssert.ok(value, message);
const assertEquals = (actual, expected) => nodeAssert.deepStrictEqual(actual, expected);

const MIGRATION = process.env.REFERRAL_MIGRATION_OVERRIDE ?? new URL(
  "../../migrations/20261106182631_referral_system.sql",
  import.meta.url,
);

const STUBS = `
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create schema extensions;
create schema vault;
create schema net;
create schema cron;
create extension pgcrypto with schema extensions;
create table auth.users (
  id uuid primary key default gen_random_uuid(),
  email text,
  email_confirmed_at timestamptz default now(),
  created_at timestamptz not null default now()
);
create function auth.uid() returns uuid language sql stable as
  $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema public, auth to anon, authenticated, service_role;
grant select on auth.users to service_role;
alter default privileges in schema public
  grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public
  grant all on functions to anon, authenticated, service_role;
create view vault.decrypted_secrets as
  select 'referral_email_pepper'::text as name, 'test-pepper'::text as decrypted_secret
  union all select 'referral_worker_secret', 'test-worker';
create table net.calls (url text, headers jsonb, body jsonb);
create function net.http_post(url text, headers jsonb, body jsonb) returns bigint
  language sql as $$ insert into net.calls values (url, headers, body) returning 1::bigint $$;
create table cron.jobs (name text, schedule text, command text);
create function cron.schedule(n text, s text, c text) returns bigint
  language sql as $$ insert into cron.jobs values (n, s, c) returning 1::bigint $$;
`;

// A free port each run, so a leftover or unrelated server can't collide with it.
const PORT = await new Promise((resolve, reject) => {
  const probe = createServer();
  probe.once("error", reject);
  probe.listen(0, "127.0.0.1", () => {
    const { port } = probe.address();
    probe.close(() => resolve(port));
  });
});

let server;
let admin;
let dataDir;

async function connect() {
  const client = new pg.Client({
    host: "localhost",
    port: PORT,
    user: "postgres",
    password: "postgres",
    database: "postgres",
  });
  await client.connect();
  return client;
}

async function setup() {
  dataDir = await mkdtemp(join(tmpdir(), "endura_referrals_"));
  server = new EmbeddedPostgres({
    databaseDir: dataDir,
    user: "postgres",
    password: "postgres",
    port: PORT,
    persistent: false,
    // Windows otherwise defaults to WIN1252; Supabase is always UTF-8.
    initdbFlags: ["--encoding=UTF8", "--locale=C"],
    onLog: () => {},
    onError: () => {},
  });
  await server.initialise();
  await server.start();
  admin = await connect();
  await admin.query(STUBS);
  // The stubs provide these; the real ones exist only on Supabase.
  const sql = (await readFile(MIGRATION, "utf8")).replace(
    /^create extension if not exists .*$/gm,
    "",
  );
  await admin.query(sql);
}

async function teardown() {
  await admin?.end().catch(() => {});
  await server?.stop().catch(() => {});
  await rm(dataDir, { recursive: true, force: true }).catch(() => {});
}

async function newUser(opts = {}) {
  const email = opts.email ?? `${crypto.randomUUID()}@example.com`;
  const { rows } = await admin.query(
    `insert into auth.users (email, email_confirmed_at, created_at)
     values ($1, case when $2 then now() end, now() - make_interval(days => $3))
     returning id`,
    [email, opts.confirmed ?? true, opts.ageDays ?? 0],
  );
  return rows[0].id;
}

/** Calls a function as a signed-in app user, over [client]. */
async function asUser(
  userId,
  fnCall,
  params = [],
  client = admin,
  role = "authenticated",
) {
  await client.query("begin");
  try {
    await client.query(`select set_config('request.jwt.claim.sub', $1, true)`, [userId]);
    await client.query(`set local role ${role}`);
    const { rows } = await client.query(`select ${fnCall} as result`, params);
    await client.query("commit");
    return rows[0].result;
  } catch (e) {
    await client.query("rollback");
    throw e;
  }
}

const generate = (uid) => asUser(uid, "public.generate_referral_code()");
const redeem = (uid, code, client = admin) =>
  asUser(uid, "public.redeem_referral_code($1)", [code], client);
const overview = (uid) => asUser(uid, "public.get_my_referrals()");

async function codeFor(referrer) {
  const res = await generate(referrer);
  assert(res.ok, JSON.stringify(res));
  return res.code;
}

async function rewards(userId) {
  const { rows } = await admin.query(
    "select * from public.referral_rewards where user_id = $1 order by created_at",
    [userId],
  );
  return rows;
}

// A second ahead by default: a real purchase comes seconds after redeeming, while
// Node's clock can trail Postgres's by a few milliseconds on Windows.
async function pay(eventId, userId, at = new Date(Date.now() + 1000)) {
  const { rows } = await admin.query(
    "select public.referral_handle_payment($1, 'INITIAL_PURCHASE', $2, $3) as r",
    [eventId, userId, at],
  );
  return rows[0].r;
}

async function refund(eventId, userId) {
  const { rows } = await admin.query(
    "select public.referral_handle_refund($1, 'CANCELLATION', $2) as r",
    [eventId, userId],
  );
  return rows[0].r;
}

async function makeDue(rewardUser) {
  await admin.query(
    "update public.referral_rewards set next_attempt_at = now() where user_id = $1",
    [rewardUser],
  );
}

async function claim(limit = 25) {
  const { rows } = await admin.query(
    "select * from public.referral_claim_due_rewards($1)",
    [limit],
  );
  return rows;
}

async function prepare(rewardId, current) {
  const { rows } = await admin.query(
    "select public.referral_prepare_reward($1, $2) as t",
    [rewardId, current],
  );
  return rows[0].t;
}

const DAY = 86_400_000;
const closeTo = (actual, expected, slackMs = 120_000) =>
  assert(
    Math.abs(actual.getTime() - expected) < slackMs,
    `${actual.toISOString()} vs ${new Date(expected).toISOString()}`,
  );

// Not node:test: embedded-postgres installs an exit hook that ends the process
// before that runner reports and forces exit code 0, so failures looked green.
let passed = 0;
const failures = [];

async function step(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`  ok    ${name}`);
  } catch (e) {
    failures.push(name);
    console.log(`  FAIL  ${name}: ${String(e?.message ?? e).slice(0, 600)}`);
  }
}

// A stuck lock must fail the run, never hang it.
setTimeout(() => {
  console.log("FAIL: timed out");
  process.exit(1);
}, 240_000).unref();

{
    try {
      await setup();
      await step("codes: free users can generate, format and uniqueness", async () => {
        const uid = await newUser();
        const a = await codeFor(uid);
        const b = await codeFor(uid);
        assert(/^END-[A-HJ-NP-Z2-9]{6}$/.test(a), a);
        assert(a !== b);
        const res = await overview(uid);
        assertEquals(res.codes.length, 2);
        assertEquals(res.codes[0].status, "active");
        assertEquals(res.code_expiry_days, 30);
      });

      await step("codes: unverified accounts can't generate", async () => {
        const uid = await newUser({ confirmed: false });
        assertEquals((await generate(uid)).reason, "not_verified");
      });

      await step("codes: active-code cap", async () => {
        const uid = await newUser();
        for (let i = 0; i < 10; i++) await codeFor(uid);
        assertEquals((await generate(uid)).reason, "too_many_active_codes");
      });

      await step("redeem: a new user gets the friend reward right away", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        const res = await redeem(friend, await codeFor(referrer));
        assertEquals(res.ok, true);
        assertEquals(res.reward_days, 30);
        const [reward] = await rewards(friend);
        assertEquals(reward.role, "friend");
        assertEquals(reward.reward_status, "pending");
        assertEquals(reward.revenuecat_customer_id, friend);
        // The referrer earns nothing until the friend pays.
        assertEquals((await rewards(referrer)).length, 0);
      });

      await step("redeem: accepts lowercase and a missing prefix", async () => {
        const referrer = await newUser();
        const code = await codeFor(referrer);
        const friend = await newUser();
        assertEquals((await redeem(friend, ` ${code.slice(4).toLowerCase()} `)).ok, true);
      });

      await step("redeem: a code works only once", async () => {
        const code = await codeFor(await newUser());
        assertEquals((await redeem(await newUser(), code)).ok, true);
        assertEquals((await redeem(await newUser(), code)).reason, "already_used");
      });

      await step("redeem: can't use your own code", async () => {
        const uid = await newUser();
        assertEquals((await redeem(uid, await codeFor(uid))).reason, "own_code");
      });

      await step("redeem: existing accounts are rejected", async () => {
        const code = await codeFor(await newUser());
        const old = await newUser({ ageDays: 15 });
        assertEquals((await redeem(old, code)).reason, "account_not_eligible");
      });

      await step("redeem: unverified accounts are rejected", async () => {
        const code = await codeFor(await newUser());
        const uid = await newUser({ confirmed: false });
        assertEquals((await redeem(uid, code)).reason, "not_verified");
      });

      await step("redeem: one account can't redeem two codes", async () => {
        const first = await codeFor(await newUser());
        const second = await codeFor(await newUser());
        const friend = await newUser();
        assertEquals((await redeem(friend, first)).ok, true);
        assertEquals((await redeem(friend, second)).reason, "already_referred");
        assertEquals((await rewards(friend)).length, 1);
      });

      await step("redeem: retrying after a dropped connection is safe", async () => {
        const code = await codeFor(await newUser());
        const friend = await newUser();
        assertEquals((await redeem(friend, code)).ok, true);
        const retry = await redeem(friend, code);
        assertEquals(retry.ok, true);
        assertEquals(retry.already_redeemed, true);
        assertEquals((await rewards(friend)).length, 1);
      });

      await step("redeem: unknown, expired and disabled codes", async () => {
        const referrer = await newUser();
        assertEquals((await redeem(await newUser(), "END-ZZZZZZ")).reason, "invalid_code");

        const expired = await codeFor(referrer);
        await admin.query(
          "update public.referral_codes set expires_at = now() - interval '1 second' where code = $1",
          [expired],
        );
        assertEquals((await redeem(await newUser(), expired)).reason, "expired");
        assertEquals(
          (await overview(referrer)).codes.find((c) => c.code === expired).status,
          "expired",
        );

        const disabled = await codeFor(referrer);
        await admin.query("select public.referral_admin_disable_code($1)", [disabled]);
        assertEquals((await redeem(await newUser(), disabled)).reason, "invalid_code");
      });

      await step("redeem: guessing is rate limited, even for a valid code", async () => {
        const valid = await codeFor(await newUser());
        const guesser = await newUser();
        for (let i = 0; i < 5; i++) {
          assertEquals((await redeem(guesser, "END-ZZZZZZ")).reason, "invalid_code");
        }
        assertEquals((await redeem(guesser, valid)).reason, "too_many_attempts");
      });

      await step("redeem: delete and re-register can't claim twice", async () => {
        const referrer = await newUser();
        const first = await newUser({ email: "some.runner+a@gmail.com" });
        assertEquals((await redeem(first, await codeFor(referrer))).ok, true);
        await admin.query("delete from auth.users where id = $1", [first]);

        const again = await newUser({ email: "SomeRunner@googlemail.com" });
        assertEquals((await redeem(again, await codeFor(referrer))).reason, "already_claimed");
      });

      await step("redeem: two new accounts can't refer each other", async () => {
        const a = await newUser();
        const b = await newUser();
        const codeFromB = await codeFor(b);
        const codeFromA = await codeFor(a);
        assertEquals((await redeem(a, codeFromB)).ok, true);
        assertEquals((await redeem(b, codeFromA)).reason, "not_eligible");
      });

      await step("limit: a referrer's yearly redemptions are capped", async () => {
        const { rows: [{ yearly_redemption_limit: original }] } = await admin.query(
          "select yearly_redemption_limit from public.referral_config",
        );
        await admin.query("update public.referral_config set yearly_redemption_limit = 2");
        try {
          const referrer = await newUser();
          const codes = [await codeFor(referrer), await codeFor(referrer), await codeFor(referrer)];
          assertEquals((await redeem(await newUser(), codes[0])).ok, true);
          assertEquals((await redeem(await newUser(), codes[1])).ok, true);
          assertEquals((await redeem(await newUser(), codes[2])).reason, "code_unavailable");
          assertEquals((await generate(referrer)).reason, "yearly_limit_reached");
        } finally {
          await admin.query(
            "update public.referral_config set yearly_redemption_limit = $1",
            [original],
          );
        }
      });

      await step("concurrency: 20 people race for one code and one wins", async () => {
        const code = await codeFor(await newUser());
        const friends = await Promise.all(Array.from({ length: 20 }, () => newUser()));
        const clients = await Promise.all(friends.map(() => connect()));
        try {
          const results = await Promise.all(
            friends.map((friend, i) => redeem(friend, code, clients[i])),
          );
          assertEquals(results.filter((r) => r.ok).length, 1);
          const { rows } = await admin.query(
            `select count(*)::int as n from public.referral_redemptions r
             join public.referral_codes c on c.id = r.referral_code_id where c.code = $1`,
            [code],
          );
          assertEquals(rows[0].n, 1);
        } finally {
          await Promise.all(clients.map((c) => c.end()));
        }
      });

      await step("concurrency: one user racing the same request gets one reward", async () => {
        const code = await codeFor(await newUser());
        const friend = await newUser();
        const clients = await Promise.all(Array.from({ length: 8 }, () => connect()));
        try {
          const results = await Promise.all(clients.map((c) => redeem(friend, code, c)));
          assert(results.every((r) => r.ok), JSON.stringify(results));
          assertEquals((await rewards(friend)).length, 1);
        } finally {
          await Promise.all(clients.map((c) => c.end()));
        }
      });

      await step("concurrency: the yearly limit holds under parallel redeems", async () => {
        await admin.query("update public.referral_config set yearly_redemption_limit = 3");
        try {
          const referrer = await newUser();
          const codes = await Promise.all(Array.from({ length: 8 }, () => codeFor(referrer)));
          const friends = await Promise.all(codes.map(() => newUser()));
          const clients = await Promise.all(codes.map(() => connect()));
          try {
            const results = await Promise.all(
              codes.map((code, i) => redeem(friends[i], code, clients[i])),
            );
            assertEquals(results.filter((r) => r.ok).length, 3);
          } finally {
            await Promise.all(clients.map((c) => c.end()));
          }
        } finally {
          await admin.query("update public.referral_config set yearly_redemption_limit = 20");
        }
      });

      await step("payment: the referrer's reward waits out the refund hold", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        const paidAt = new Date(Date.now() + 1000);

        const res = await pay(crypto.randomUUID(), friend, paidAt);
        assertEquals(res.qualified, true);

        const [reward] = await rewards(referrer);
        assertEquals(reward.role, "referrer");
        assertEquals(reward.reward_status, "pending");
        closeTo(reward.next_attempt_at, paidAt.getTime() + 14 * DAY);

        const claimed = await claim();
        assert(!claimed.some((r) => r.user_id === referrer), "claimed during the hold");
      });

      await step("payment: repeated webhook events change nothing", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        const eventId = crypto.randomUUID();
        assertEquals((await pay(eventId, friend)).qualified, true);
        assertEquals((await pay(eventId, friend)).reason, "duplicate_event");
        // A later renewal, a new event, isn't a second first payment either.
        assertEquals((await pay(crypto.randomUUID(), friend)).reason, "no_pending_redemption");
        assertEquals((await rewards(referrer)).length, 1);
      });

      await step("payment: a purchase before redeeming doesn't count", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        const res = await pay(crypto.randomUUID(), friend, new Date(Date.now() - DAY));
        assertEquals(res.reason, "paid_before_redemption");
        assertEquals((await rewards(referrer)).length, 0);
      });

      await step("payment: someone with no referral is ignored", async () => {
        const res = await pay(crypto.randomUUID(), await newUser());
        assertEquals(res.reason, "no_pending_redemption");
      });

      await step("refund: during the hold it cancels the referrer's reward", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        await pay(crypto.randomUUID(), friend);

        assertEquals((await refund(crypto.randomUUID(), friend)).cancelled, true);
        assertEquals((await rewards(referrer))[0].reward_status, "cancelled");
        assertEquals((await pay(crypto.randomUUID(), friend)).reason, "no_pending_redemption");
      });

      await step("refund: after the grant the reward stays", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        await pay(crypto.randomUUID(), friend);
        const [reward] = await rewards(referrer);
        await admin.query("select public.referral_mark_reward_granted($1)", [reward.id]);

        assertEquals((await refund(crypto.randomUUID(), friend)).reason, "reward_already_granted");
        assertEquals((await rewards(referrer))[0].reward_status, "granted");
      });

      await step("worker: claiming takes one reward per user at a time", async () => {
        const referrer = await newUser();
        const a = await newUser();
        const b = await newUser();
        await redeem(a, await codeFor(referrer));
        await redeem(b, await codeFor(referrer));
        await pay(crypto.randomUUID(), a);
        await pay(crypto.randomUUID(), b);
        await makeDue(referrer);

        const first = (await claim()).filter((r) => r.user_id === referrer);
        assertEquals(first.length, 1);
        assertEquals(first[0].reward_status, "processing");
        assertEquals((await claim()).filter((r) => r.user_id === referrer).length, 0);

        await admin.query("select public.referral_mark_reward_granted($1)", [first[0].id]);
        assertEquals((await claim()).filter((r) => r.user_id === referrer).length, 1);
      });

      await step("worker: a crashed worker's claim is reclaimed", async () => {
        const friend = await newUser();
        await redeem(friend, await codeFor(await newUser()));
        const [claimed] = (await claim()).filter((r) => r.user_id === friend);
        await admin.query(
          `update public.referral_rewards
              set processing_started_at = now() - interval '6 minutes' where id = $1`,
          [claimed.id],
        );
        const [again] = (await claim()).filter((r) => r.user_id === friend);
        assertEquals(again.id, claimed.id);
        assertEquals(again.attempts, 2);
      });

      await step("expiry: 30 days from now for a free user", async () => {
        const friend = await newUser();
        await redeem(friend, await codeFor(await newUser()));
        const [reward] = await rewards(friend);
        closeTo(await prepare(reward.id, null), Date.now() + 30 * DAY);
      });

      await step("expiry: paid access is never shortened", async () => {
        const friend = await newUser();
        await redeem(friend, await codeFor(await newUser()));
        const [reward] = await rewards(friend);
        const paidUntil = new Date(Date.now() + 300 * DAY);
        closeTo(await prepare(reward.id, paidUntil), paidUntil.getTime() + 30 * DAY);
      });

      await step("expiry: a retry reuses the saved target", async () => {
        const friend = await newUser();
        await redeem(friend, await codeFor(await newUser()));
        const [reward] = await rewards(friend);
        const first = await prepare(reward.id, null);
        // RevenueCat now reports our own grant as the current expiry.
        const second = await prepare(reward.id, first);
        assertEquals(second.getTime(), first.getTime());
      });

      await step("expiry: several rewards stack", async () => {
        const referrer = await newUser();
        const a = await newUser();
        const b = await newUser();
        await redeem(a, await codeFor(referrer));
        await redeem(b, await codeFor(referrer));
        await pay(crypto.randomUUID(), a);
        await pay(crypto.randomUUID(), b);
        const [first, second] = await rewards(referrer);

        const firstTarget = await prepare(first.id, null);
        await admin.query("select public.referral_mark_reward_granted($1)", [first.id]);
        // Even if RevenueCat's read is stale, the saved grant still counts.
        closeTo(await prepare(second.id, null), firstTarget.getTime() + 30 * DAY);
      });

      await step("failure: a RevenueCat outage leaves records intact and retryable", async () => {
        const friend = await newUser();
        await redeem(friend, await codeFor(await newUser()));
        const [claimed] = (await claim()).filter((r) => r.user_id === friend);

        const { rows: [{ s }] } = await admin.query(
          "select public.referral_mark_reward_error($1, 'HTTP 503', true) as s",
          [claimed.id],
        );
        assertEquals(s, "pending");

        const [reward] = await rewards(friend);
        assertEquals(reward.last_error, "HTTP 503");
        assert(reward.next_attempt_at.getTime() > Date.now(), "retry is delayed");
        const { rows } = await admin.query(
          "select qualification_status from public.referral_redemptions where referred_user_id = $1",
          [friend],
        );
        assertEquals(rows[0].qualification_status, "awaiting_payment");
      });

      await step("failure: gives up after max attempts, and admin can retry", async () => {
        const friend = await newUser();
        await redeem(friend, await codeFor(await newUser()));
        const [reward] = await rewards(friend);
        await admin.query("update public.referral_rewards set attempts = 10 where id = $1", [reward.id]);
        const { rows: [{ s }] } = await admin.query(
          "select public.referral_mark_reward_error($1, 'HTTP 503', true) as s",
          [reward.id],
        );
        assertEquals(s, "failed");

        const { rows: failed } = await admin.query(
          "select id from public.referral_admin_failed_rewards where id = $1",
          [reward.id],
        );
        assertEquals(failed.length, 1);

        await admin.query("select public.referral_admin_retry_failed_rewards()");
        assertEquals((await rewards(friend))[0].reward_status, "pending");
      });

      await step("deletion: rewards for a deleted account are cancelled", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        await pay(crypto.randomUUID(), friend);
        const [reward] = await rewards(referrer);

        await admin.query("delete from auth.users where id = $1", [referrer]);
        await admin.query("select public.referral_cron_tick()");

        const { rows } = await admin.query(
          "select reward_status from public.referral_rewards where id = $1",
          [reward.id],
        );
        assertEquals(rows[0].reward_status, "cancelled");
      });

      await step("admin: blocking stops a user taking part", async () => {
        const uid = await newUser();
        const code = await codeFor(uid);
        await admin.query("select public.referral_admin_block_user($1, 'test')", [uid]);
        assertEquals((await generate(uid)).reason, "not_eligible");
        assertEquals((await redeem(await newUser(), code)).reason, "invalid_code");
      });

      await step("admin: a burst of redemptions raises one flag", async () => {
        const referrer = await newUser();
        for (let i = 0; i < 6; i++) {
          assertEquals((await redeem(await newUser(), await codeFor(referrer))).ok, true);
        }
        const { rows } = await admin.query(
          "select reason from public.referral_flags where user_id = $1",
          [referrer],
        );
        assertEquals(rows.map((r) => r.reason), ["redemption_burst"]);
      });

      await step("config: the kill switch stops generate and redeem", async () => {
        const code = await codeFor(await newUser());
        const uid = await newUser();
        await admin.query("update public.referral_config set enabled = false");
        try {
          assertEquals((await generate(uid)).reason, "program_disabled");
          assertEquals((await redeem(uid, code)).reason, "program_disabled");
        } finally {
          await admin.query("update public.referral_config set enabled = true");
        }
      });

      await step("overview: the referrer never sees who redeemed", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        const res = JSON.stringify(await overview(referrer));
        assert(!res.includes(friend), "friend's id leaked");
        assert(!res.includes("last_error"), "internal field leaked");
      });

      await step("overview: counts only granted rewards", async () => {
        const referrer = await newUser();
        const friend = await newUser();
        await redeem(friend, await codeFor(referrer));
        await pay(crypto.randomUUID(), friend);
        let res = await overview(referrer);
        assertEquals(res.successful_referrals, 0);
        assertEquals(res.days_earned, 0);
        assertEquals(res.codes[0].friend_status, "qualified");
        assertEquals(res.codes[0].reward_status, "pending");
        assert(res.codes[0].reward_available_at, "shows when the reward arrives");

        const [reward] = await rewards(referrer);
        await admin.query("select public.referral_mark_reward_granted($1)", [reward.id]);
        res = await overview(referrer);
        assertEquals(res.successful_referrals, 1);
        assertEquals(res.days_earned, 30);
        assertEquals(res.can_redeem, true);
      });

      await step("security: signed-out callers are refused", async () => {
        await admin.query("begin");
        await admin.query("set local role anon");
        let denied = false;
        try {
          await admin.query("select public.generate_referral_code()");
        } catch {
          denied = true;
        }
        await admin.query("rollback");
        assert(denied, "anon could call generate_referral_code");
      });

      await step("security: app users can't read tables or call privileged functions", async () => {
        const uid = await newUser();
        const forbidden = [
          "select * from public.referral_codes",
          "select * from public.referral_redemptions",
          "select * from public.referral_rewards",
          "select * from public.referral_identity_ledger",
          "select * from public.referral_config",
          "select * from public.referral_flags",
          "select * from public.referral_admin_summary",
          "update public.referral_rewards set reward_status = 'granted'",
          "insert into public.referral_identity_ledger values ('x')",
          "select public.referral_mark_reward_granted(gen_random_uuid())",
          "select public.referral_claim_due_rewards(1)",
          "select public.referral_prepare_reward(gen_random_uuid(), now())",
          "select public.referral_handle_payment('x', 'x', gen_random_uuid(), now())",
          "select public.referral_handle_refund('x', 'x', gen_random_uuid())",
          "select public.referral_admin_block_user(gen_random_uuid(), 'x')",
          "select public.referral_admin_retry_failed_rewards()",
          "select public.referral_cron_tick()",
          "select public.referral_wake_worker()",
        ];
        for (const statement of forbidden) {
          await admin.query("begin");
          await admin.query(`select set_config('request.jwt.claim.sub', $1, true)`, [uid]);
          await admin.query("set local role authenticated");
          let denied = false;
          try {
            await admin.query(statement);
          } catch {
            denied = true;
          }
          await admin.query("rollback");
          assert(denied, `allowed: ${statement}`);
        }
      });

      await step("wake-up: redeeming pings the worker with its secret", async () => {
        await admin.query("delete from net.calls");
        await redeem(await newUser(), await codeFor(await newUser()));
        const { rows } = await admin.query("select url, headers from net.calls");
        assertEquals(rows.length, 1);
        assert(rows[0].url.endsWith("/process-referral-rewards"));
        assertEquals(rows[0].headers["x-worker-secret"], "test-worker");
      });

      await step("migration: running it again changes nothing", async () => {
        const sql = (await readFile(MIGRATION, "utf8")).replace(
          /^create extension if not exists .*$/gm,
          "",
        );
        await admin.query(sql);
        const { rows } = await admin.query("select count(*)::int as n from public.referral_config");
        assertEquals(rows[0].n, 1);
      });
    } catch (e) {
      failures.push("setup");
      console.log(`  FAIL  setup: ${e?.message ?? e}`);
    } finally {
      await teardown();
    }
}

console.log(`${passed} passed, ${failures.length} failed`);
process.exit(failures.length === 0 ? 0 : 1);
