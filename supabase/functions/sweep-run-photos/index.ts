// Weekly orphan sweep for the private `run-photos` Storage bucket.
//
// Photos live at {user_id}/{cloud_run_id}/{photo_id}.jpg and {photo_id}_t.jpg,
// with one public.run_photos row per photo (storage_path, thumb_path). The app
// removes objects best-effort, so objects whose row never got written (or whose
// run was deleted while cleanup failed) can linger. This walks the bucket and
// removes objects that no row references AND that are older than 24 hours, so
// in-flight uploads are never touched.
//
// Requires secrets (supabase secrets set ...):
//   RUN_PHOTO_SWEEP_SECRET   same value as Vault secret 'run_photo_sweep_secret'
// (SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by the platform.)
//
// verify_jwt = false (config.toml, like process-referral-rewards): the caller is
// pg_cron via pg_net, authenticated by the x-worker-secret header instead.
//
// Query params:  ?dry_run=1  report what would be removed without deleting.
// Response:      { scanned, orphans, removed, dry_run, truncated }
//
// Manual dry run:
//   curl -X POST -H "x-worker-secret: $SECRET" \
//     "https://<project>.supabase.co/functions/v1/sweep-run-photos?dry_run=1"

import { createClient } from "npm:@supabase/supabase-js@2";


const BUCKET = "run-photos";
const PAGE_SIZE = 1000;
const MAX_SCANNED = 20_000;
// Stop well inside the Edge Function wall-clock limit (~150 s). Orphans are
// removed folder by folder, so a stopped run still keeps what it cleaned.
const TIME_BUDGET_MS = 100_000;
const MAX_DEPTH = 4; // {user}/{run}/{file} is depth 2; the slack tolerates strays.
const MIN_AGE_MS = 24 * 60 * 60 * 1000;
const LOOKUP_BATCH = 50;
const REMOVE_BATCH = 100;

interface Entry {
  name: string;
  id: string | null; // null for folder placeholders
  created_at?: string | null;
}

Deno.serve(async (req) => {
  const secret = Deno.env.get("RUN_PHOTO_SWEEP_SECRET") ?? "";
  if (!secretsMatch(req.headers.get("x-worker-secret"), secret)) {
    return json({ error: "unauthorized" }, 401);
  }

  const dryRun = new URL(req.url).searchParams.get("dry_run") === "1";
  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const bucket = db.storage.from(BUCKET);
  const startedAt = Date.now();
  const cutoff = startedAt - MIN_AGE_MS;

  let scanned = 0;
  let orphanCount = 0;
  let removed = 0;
  let truncated = false;
  const outOfBudget = () =>
    scanned >= MAX_SCANNED || Date.now() - startedAt > TIME_BUDGET_MS;

  // Removes [paths] now (unless dry run). A failed batch is logged and left
  // for the next weekly run.
  async function removeNow(paths: string[]): Promise<void> {
    orphanCount += paths.length;
    if (dryRun) return;
    for (let i = 0; i < paths.length; i += REMOVE_BATCH) {
      const chunk = paths.slice(i, i + REMOVE_BATCH);
      const { data, error } = await bucket.remove(chunk);
      if (error) {
        console.error(`[sweep-run-photos] remove failed: ${error.message}`);
        continue;
      }
      removed += data?.length ?? 0;
    }
  }

  // Checks object paths against run_photos in batches; returns the orphans.
  // Throws on any query error so a failed lookup can never lead to deletions.
  async function findOrphans(paths: string[]): Promise<string[]> {
    const referenced = new Set<string>();
    for (let i = 0; i < paths.length; i += LOOKUP_BATCH) {
      const chunk = paths.slice(i, i + LOOKUP_BATCH);
      const [byObject, byThumb] = await Promise.all([
        db.from("run_photos").select("storage_path, thumb_path")
          .in("storage_path", chunk),
        db.from("run_photos").select("storage_path, thumb_path")
          .in("thumb_path", chunk),
      ]);
      const err = byObject.error ?? byThumb.error;
      if (err) throw new Error(`lookup failed: ${err.message}`);
      for (const row of [...(byObject.data ?? []), ...(byThumb.data ?? [])]) {
        if (row.storage_path) referenced.add(row.storage_path);
        if (row.thumb_path) referenced.add(row.thumb_path);
      }
    }
    return paths.filter((p) => !referenced.has(p));
  }

  // Every entry of one folder level (all pages), before anything in it is
  // deleted — so deletes never shift the listing offsets.
  async function listAll(prefix: string): Promise<Entry[]> {
    const all: Entry[] = [];
    for (let offset = 0; ; offset += PAGE_SIZE) {
      const { data, error } = await bucket.list(prefix, {
        limit: PAGE_SIZE,
        offset,
        sortBy: { column: "name", order: "asc" },
      });
      if (error) throw new Error(`list '${prefix}' failed: ${error.message}`);
      const page = (data ?? []) as Entry[];
      all.push(...page);
      if (page.length < PAGE_SIZE) return all;
    }
  }

  // Sweeps one folder: its files first (orphans removed straight away), then
  // its sub-folders. A lookup error throws before this folder deletes anything.
  async function walk(prefix: string, depth: number): Promise<void> {
    const entries = await listAll(prefix);
    const candidates: string[] = [];
    const folders: string[] = [];
    for (const e of entries) {
      const path = prefix ? `${prefix}/${e.name}` : e.name;
      if (e.id === null) {
        if (depth < MAX_DEPTH) folders.push(path);
        continue;
      }
      scanned++;
      const created = e.created_at ? Date.parse(e.created_at) : NaN;
      // Unknown or recent timestamp: leave it for a later run.
      if (Number.isFinite(created) && created < cutoff) candidates.push(path);
    }
    if (candidates.length > 0) await removeNow(await findOrphans(candidates));
    // Top level: random order, so a run that stops early doesn't always leave
    // the same (alphabetically late) users unswept.
    if (depth === 0) shuffle(folders);
    for (const folder of folders) {
      if (outOfBudget()) {
        truncated = true;
        return;
      }
      await walk(folder, depth + 1);
    }
  }

  try {
    await walk("", 0);
  } catch (e) {
    console.error(`[sweep-run-photos] aborted: ${(e as Error).message}`);
    return json({ error: "sweep failed", scanned, removed }, 500);
  }

  const result = {
    scanned,
    orphans: orphanCount,
    removed,
    dry_run: dryRun,
    truncated,
  };
  console.log(`[sweep-run-photos] ${JSON.stringify(result)}`);
  return json(result, 200);
});

function shuffle<T>(items: T[]): void {
  for (let i = items.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [items[i], items[j]] = [items[j], items[i]];
  }
}

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

// Constant-time secret comparison. An empty expected secret never matches, so
// the sweep can't run before RUN_PHOTO_SWEEP_SECRET is set.
function secretsMatch(actual: string | null, expected: string): boolean {
  if (actual === null || expected.length === 0) return false;
  const a = new TextEncoder().encode(actual);
  const b = new TextEncoder().encode(expected);
  let diff = a.length ^ b.length;
  for (let i = 0; i < b.length; i++) {
    diff |= (a[i] ?? 0) ^ b[i];
  }
  return diff === 0;
}
