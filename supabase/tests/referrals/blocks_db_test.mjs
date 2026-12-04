// Runs the athlete-blocks migration against a throwaway local Postgres and
// checks it as two signed-in athletes would see it. Touches nothing remote.
//
//   cd supabase/tests/referrals && npm install && node blocks_db_test.mjs
//
// Base tables are small stubs shaped like the real ones; the content-report
// migrations and the blocks migration are the real files.

import { strict as assert } from "node:assert";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";

import EmbeddedPostgres from "embedded-postgres";
import pg from "pg";

const migration = (name) =>
  readFile(new URL(`../../migrations/${name}`, import.meta.url), "utf8");

const STUBS = `
create role anon nologin;
create role authenticated nologin;
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as
  $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema public, auth to anon, authenticated;
alter default privileges in schema public grant all on tables to authenticated;
alter default privileges in schema public grant all on functions to authenticated;

create table public.profiles (
  id uuid primary key references auth.users, display_name text, avatar_url text,
  bio text, city text, country text, is_public boolean not null default true,
  is_pro boolean default false, total_distance_meters numeric, total_runs int,
  total_moving_seconds int, total_elevation_meters int, best_5k_seconds int,
  best_10k_seconds int, best_half_marathon_seconds int);
create table public.follows (
  follower_id uuid references auth.users on delete cascade,
  following_id uuid references auth.users on delete cascade,
  status text not null default 'accepted',
  primary key (follower_id, following_id));
create table public.runs (
  id bigint primary key, user_id uuid references auth.users,
  visibility text not null default 'everyone');
create table public.activity_comments (
  id uuid primary key default gen_random_uuid(), run_id bigint, user_id uuid);
create table public.activity_reactions (
  run_id bigint, user_id uuid, unique (run_id, user_id));
create table public.run_photos (
  id uuid primary key default gen_random_uuid(), user_id uuid);

create function public.is_profile_public(target uuid) returns boolean
  language sql stable security definer set search_path = '' as
  $$ select coalesce((select is_public from public.profiles where id = target), false) $$;
create function public.can_view_athlete(target uuid) returns boolean
  language sql stable security definer set search_path = '' as
  $$ select public.is_profile_public(target) $$;
create function public.can_view_run(owner uuid, vis text) returns boolean
  language sql stable security definer set search_path = '' as
  $$ select true $$;
create function public.can_view_run_id(p_run_id bigint) returns boolean
  language sql stable security definer set search_path = '' as
  $$ select coalesce((select public.can_view_run(r.user_id, r.visibility)
       from public.runs r where r.id = p_run_id), false) $$;

alter table public.follows enable row level security;
alter table public.runs enable row level security;
alter table public.activity_comments enable row level security;
alter table public.activity_reactions enable row level security;
create policy "Visible runs are readable" on public.runs
  for select to authenticated using (public.can_view_run(user_id, visibility));
create policy "Either side can remove a follow" on public.follows
  for delete to authenticated
  using (follower_id = auth.uid() or following_id = auth.uid());
create policy "Users can comment as themselves on visible runs"
  on public.activity_comments for insert to authenticated
  with check (user_id = auth.uid() and public.can_view_run_id(run_id));
create policy "Users can react as themselves on visible runs"
  on public.activity_reactions for insert to authenticated
  with check (user_id = auth.uid() and public.can_view_run_id(run_id));
`;

const A = "00000000-0000-0000-0000-00000000000a"; // blocks
const B = "00000000-0000-0000-0000-00000000000b"; // gets blocked
const C = "00000000-0000-0000-0000-00000000000c"; // bystander

const port = await new Promise((resolve, reject) => {
  const probe = createServer();
  probe.once("error", reject);
  probe.listen(0, "127.0.0.1", () => {
    const { port } = probe.address();
    probe.close(() => resolve(port));
  });
});

const dir = await mkdtemp(join(tmpdir(), "endura_blocks_"));
const server = new EmbeddedPostgres({
  databaseDir: dir, user: "postgres", password: "postgres", port,
  persistent: false, initdbFlags: ["--encoding=UTF8", "--locale=C"],
  onLog: () => {}, onError: () => {},
});
let db;
let failed = false;

// One statement as a signed-in athlete (role + JWT claim, then reset).
async function as(user, sql, params) {
  await db.query("set role authenticated");
  await db.query("select set_config('request.jwt.claim.sub', $1, false)", [user]);
  try {
    return await db.query(sql, params);
  } finally {
    await db.query("reset role");
  }
}
const count = async (user, sql) => Number((await as(user, sql)).rows[0].count);
const rejects = (user, sql) => assert.rejects(as(user, sql));

try {
  await server.initialise();
  await server.start();
  db = new pg.Client({
    host: "localhost", port, user: "postgres", password: "postgres",
    database: "postgres",
  });
  await db.connect();
  await db.query(STUBS);
  await db.query(await migration("20261109114613_content_reports.sql"));
  await db.query(await migration("20261124141558_content_reports_runs.sql"));
  const blocks = await migration("20261204174824_athlete_blocks.sql");
  await db.query(blocks);
  await db.query(blocks); // idempotent

  for (const [id, name] of [[A, "Asha"], [B, "Bala"], [C, "Chitra"]]) {
    await db.query("insert into auth.users values ($1)", [id]);
    await db.query(
      "insert into public.profiles (id, display_name, city) values ($1, $2, 'Kovai')",
      [id, name],
    );
  }
  await db.query(`insert into public.follows values
    ('${A}','${B}'), ('${B}','${A}'), ('${C}','${B}')`);
  await db.query(`insert into public.runs values (1,'${A}'), (2,'${B}'), (3,'${C}')`);
  await db.query(`insert into public.activity_comments (run_id, user_id) values
    (1,'${B}'), (3,'${B}'), (3,'${C}')`);
  await db.query(`insert into public.activity_reactions values (1,'${B}'), (3,'${B}')`);

  // Before: everything visible.
  assert.equal(await count(B, `select count(*) from runs where user_id='${A}'`), 1);
  assert.equal(await count(A, "select count(*) from activity_comments where run_id=3"), 2);

  // You can only block as yourself, and not yourself.
  await rejects(B, `insert into blocks (blocker_id, blocked_id) values ('${A}','${C}')`);
  await rejects(A, `insert into blocks (blocked_id) values ('${A}')`);
  await as(A, `insert into blocks (blocked_id) values ('${B}')`);

  // Both follow edges are gone; the bystander's follow stays.
  assert.equal((await db.query("select count(*) from follows")).rows[0].count, "1");
  // Only the blocker can see the block.
  assert.equal(await count(A, "select count(*) from blocks"), 1);
  assert.equal(await count(B, "select count(*) from blocks"), 0);
  // Runs hidden both ways.
  assert.equal(await count(B, `select count(*) from runs where user_id='${A}'`), 0);
  assert.equal(await count(A, `select count(*) from runs where user_id='${B}'`), 0);
  // The blocked person can't find the blocker; the blocker still sees a name,
  // without private details.
  assert.equal(await count(B, `select count(*) from public_profiles where id='${A}'`), 0);
  const seen = (await as(A, `select display_name, city from public_profiles where id='${B}'`)).rows[0];
  assert.deepEqual(seen, { display_name: "Bala", city: null });
  // Their comments and cheers are hidden from me, even on a third run.
  assert.equal(await count(A, "select count(*) from activity_comments"), 1);
  assert.equal(await count(A, "select count(*) from activity_reactions"), 0);
  // …but not from the bystander.
  assert.equal(await count(C, "select count(*) from activity_comments where run_id=3"), 2);
  // No follow, comment or cheer across the block, either way.
  await rejects(B, `insert into follows values ('${B}','${A}')`);
  await rejects(A, `insert into follows values ('${A}','${B}')`);
  await rejects(B, `insert into activity_comments (run_id, user_id) values (1,'${B}')`);
  await rejects(A, `insert into activity_reactions values (2,'${A}')`);
  // Can't ask about a block between two other people.
  assert.equal((await as(C, `select blocked_with('${A}') as x`)).rows[0].x, false);

  // Report a person: works (even after blocking), once, never yourself.
  await as(A, `insert into content_reports (target_type, target_id, reason)
    values ('athlete','${B}','harassment')`);
  await rejects(A, `insert into content_reports (target_type, target_id, reason)
    values ('athlete','${B}','spam')`);
  await rejects(A, `insert into content_reports (target_type, target_id, reason)
    values ('athlete','${A}','spam')`);

  // Unblock restores visibility (follows stay removed).
  await as(A, `delete from blocks where blocked_id='${B}'`);
  assert.equal(await count(B, `select count(*) from public_profiles where id='${A}'`), 1);
  assert.equal(await count(B, `select count(*) from runs where user_id='${A}'`), 1);
  await as(B, `insert into follows values ('${B}','${A}')`);

  console.log("blocks migration: all checks passed");
} catch (e) {
  failed = true;
  console.error(e);
} finally {
  await db?.end().catch(() => {});
  await server.stop().catch(() => {});
  await rm(dir, { recursive: true, force: true }).catch(() => {});
}
process.exit(failed ? 1 : 0);
