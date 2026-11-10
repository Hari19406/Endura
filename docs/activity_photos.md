# Activity Photos — research & design (Endura)

Status: **design only, nothing built.** Researched 2026-11-09 against `main` @ 7f0e7bb + working tree.

Goal: let a runner attach several photos to a finished run, show them on the activity
detail screen and in friends' feed, and add, delete or reorder them later.

---

## 1. How Strava does it

| Aspect | Strava behaviour | What Endura should do |
|---|---|---|
| Count | No hard cap on attached media. Mobile shows 6, web shows 12 ([Strava support](https://support.strava.com/en-us/articles/15401859-adding-videos-and-photos-to-your-activity)) | Hard cap of **5 per run** at launch (decided 2026-11-09), enforced in the DB. Raise it later by changing one constant in the trigger and one in the app. |
| When | Add media any time after the activity ends, from the post-save screen or "Edit activity" | Same: from the post-run summary, or later from the activity detail screen |
| Highlight | Long-press a thumbnail and choose "Set as highlight". The highlight leads the feed card ([Cycling Weekly](https://cyclingweekly.com/fitness/strava-quietly-rolls-out-video-sharing-function)) | Use **position 0 as the cover**. Reordering *is* choosing the highlight, so we don't need a separate flag. |
| Reorder / delete | "Edit media" screen: drag to reorder, tap a photo and choose Delete | Owner-only editor sheet with drag-reorder and delete |
| Feed | A media carousel on the card. The highlight shows large and the map is one of the slides | A carousel that replaces today's map slot on `RunFeedCard`, with the cover first and the map as the last slide |
| Privacy | Photos follow activity visibility, with an option to hide photos from the public. Map privacy does *not* hide photos ([Tom's Guide](https://www.tomsguide.com/wellness/fitness/how-to-adjust-your-strava-privacy-settings), [Kaspersky](https://www.kaspersky.com/blog/running-apps-privacy-settings-part2-strava/52409)) | Photos follow `can_view_athlete()`, exactly like the run itself. Strip EXIF/GPS on device. |
| Moderation | Activities and media can be flagged ([Strava support](https://support.strava.com/hc/en-us/articles/216917387-Flagging-Activities)) | We need a report path. See §10: Endura has **none** today, even for comments. |

Video is out of scope. Strava added video in 2022, and it costs roughly 10× more in storage and egress.

---

## 2. What exists in Endura today (integration points)

**Run model.** The real model is **`RunRecord`** (`lib/utils/database_service.dart:17`, SQLite schema **v16**).
`RunHistory` (`lib/utils/stats.dart:3`) is a legacy lightweight struct. **Don't extend it.**

**Cloud row.** `public.runs` has a `bigint id`. `CloudSyncService.uploadRun`
(`lib/services/cloud_sync_service.dart:41`) upserts it on `(user_id, date)` and already gets
the new `id` back from `.select('id')`. It then backs up telemetry to the owner-only
child table `run_telemetry` (FK `on delete cascade`). **That child-table pattern is the template for photos.**

**No local↔cloud id mapping.** Every edit (`updateRunTitle`, `updateRunRpe` …) and every social action
(`ActivityDetailScreen._resolveRunId`, `activity_detail_screen.dart:465`) re-finds the cloud row
with a ±1-minute date window plus distance (`resolveCloudRunId`, `cloud_sync_service.dart:516`).
Photos would add a third heavy user of that lookup. See Phase 0.

**Feed.** `SocialService.fetchFriendsFeed` → `SupabaseFeedStore.runsForUsers` (`select *` from
`runs`, keyset by `date`), then one batch query each for comment counts, reaction counts and viewer
reactions (`social_service.dart:205-250`). `FeedRun.fromRows` builds the card model.
**Photos slot in as one more batch query of the same shape.**

**Visibility.** `public.can_view_athlete(target)` (migration `20261024191503`) means self, a public
profile, or an accepted follower. `runs`, `activity_comments` and `activity_reactions` SELECT policies
all use it. Photos must use the same function so a private athlete's photos are never readable by
non-followers.

**Detail screen.** `ActivityDetailScreen` + `ActivityDetail` (`lib/models/activity_telemetry.dart:148`)
has `runId` and `runIdIsCloud`. It's built `fromRunRecord` (own runs) or `fromFeedRun` (friends).
The body is a single `Column` (`activity_detail_screen.dart:689`): header → summary grid → shoe → route → …

**Post-run.** `RunSummaryScreen` (`lib/screens/run_screen_summary.dart`) already persists an editable
title on exit (`_persistTitle`). It finds its own record through `_savedRunRecord()`, which checks that
the newest run's timestamp is within 5 s of this one.

**Storage precedent.** Bucket `avatars` (migration `20260906000004`): **public**, 256 KB limit,
JPEG/PNG/WebP, filename-prefix RLS. Client compression is `AvatarCompressor`
(`lib/utils/image_compress.dart`, pure-Dart `package:image`). Avatar pick flow:
`edit_athlete_profile_screen.dart:62` (`image_picker` → `image_cropper` → compress → `ProfileService.uploadAvatar`).

**Already in pubspec:** `image_picker ^1.1.2`, `image_cropper ^8.0.0`, `image ^4.2.0`,
`path_provider`, `supabase_flutter ^2.3.0`. **iOS** `NSPhotoLibraryUsageDescription` is present.
**Android**: image_picker uses the system Photo Picker on 13+, so no media permission is needed.
**Not present:** any disk image cache (`cached_network_image`). All network images are bare `NetworkImage`.

### Existing gaps this feature exposes (fix first)

1. **Deleting a run never deletes the cloud row.** `DatabaseService.deleteRun` (`database_service.dart:757`)
   is local-only, and every caller (You tab, History, Run detail, watch import, summary "Discard") stops there.
   The only cloud delete is `deleteAllCloudRuns`. So a "deleted" run **stays in followers' feeds today**.
   With photos, a deleted run's photos would stay visible to friends. That's a privacy bug, so it blocks the feature.
2. **Account deletion only deletes `runs` rows.** FK cascades will remove `run_photos` rows, but
   **Storage objects are not rows you can cascade**. Supabase blocks direct SQL deletes on
   `storage.objects`, so objects must be removed through the Storage API. Without that, every deleted
   account leaves its photos behind.
3. **No report/block mechanism for user-generated content.** Comments are already UGC. Photos make
   App Store guideline 1.2 (UGC needs reporting, blocking and a moderation path) much harder to ignore.

---

## 3. Recommended architecture

```
Gallery ──image_picker (native downscale, JPEG)──► PhotoProcessor (Isolate.run, package:image)
                                                    • bake EXIF orientation, then STRIP EXIF/GPS
                                                    • display.jpg  ≤1600px  q≈80  (~250–400 KB)
                                                    • thumb.jpg    ≤480px   q≈75  (~35–60 KB)
                                                          │
                              app documents dir ◄─────────┘
                              SQLite run_photos (outbox, state=pending)
                                                          │  RunPhotoService.pushPending()
                                                          ▼  (after uploadRun gives cloud id; on launch/resume)
                       Storage bucket `run-photos` (PRIVATE)  ──►  public.run_photos row
                       {uid}/{runCloudId}/{photoId}.jpg               (RLS = can_view_athlete)
                       {uid}/{runCloudId}/{photoId}_t.jpg
                                                          │
          Feed: one batch select run_photos + one createSignedUrls(thumbs) per page
          Detail: own run → local files first; friend's run → signed URLs
```

Decisions and why:

- **Child table, not a JSON column on `runs`.** Reorder and delete become single-row operations, RLS stays
  per-row, and the 5-photo cap and FK cascade come for free. This matches `run_telemetry`,
  `activity_comments` and `activity_reactions`.
- **Private bucket + signed URLs, not public like `avatars`.** Avatars are low-risk, but run photos
  often show faces, homes and children. A public bucket serves any object to anyone holding the URL,
  which would bypass private profiles and follow requests. Private buckets enforce RLS on download too
  ([Supabase docs](https://supabase.com/docs/guides/storage/buckets/fundamentals)).
  The cost is one `createSignedUrls` round trip per feed page. That's acceptable, since the feed already
  makes four.
- **Two client-made renditions, no Supabase Image Transformations.** Transformations are Pro-only and billed
  per origin image. Client-side renditions work on any plan and keep feed egress at the thumbnail size.
- **Process on device in an isolate with `package:image`.** It's already a dependency and already used for
  avatars. Letting image_picker downscale natively first (`maxWidth/maxHeight: 2048`) keeps the isolate's
  decode cheap. Passing those options also makes iOS hand back JPEG instead of HEIC, which `package:image`
  can't decode.
- **Local outbox in SQLite.** Runs often end offline or in poor signal (parks, trails) and may not be in the
  cloud yet. Photos must survive the app closing and upload later. This is the same model as
  `synced_to_cloud` / `telemetry_synced`.
- **One new dependency: `cached_network_image`** (pulls in `flutter_cache_manager`). Signed URLs change
  every time they're minted, so `Image.network`'s URL-keyed cache would re-download every photo on every
  launch. `CachedNetworkImage(cacheKey: storagePath)` gives a disk cache keyed on the stable path. It's the
  single biggest egress saving available, which is why it's worth adding. Everything else (reorder grid,
  full-screen viewer, pinch-zoom) uses built-in widgets: `ReorderableListView`, `PageView`, `InteractiveViewer`, `Hero`.

---

## 4. Database schema

### Cloud — `supabase migration new run_photos`

```sql
-- Photos attached to a run. Objects live in the private `run-photos` bucket at
-- {user_id}/{run_id}/{id}.jpg (+ {id}_t.jpg thumbnail). Readable exactly when
-- the run is (can_view_athlete). Deleted with the run / account (rows only —
-- storage objects are removed by the client + the orphan sweep).

create table if not exists public.run_photos (
  id           uuid primary key,                  -- client-generated (idempotent retries)
  run_id       bigint not null references public.runs(id) on delete cascade,
  user_id      uuid   not null references auth.users(id) on delete cascade,
  storage_path text   not null unique,            -- display rendition
  thumb_path   text   not null unique,
  position     smallint not null default 0,       -- 0 = cover
  width        integer,
  height       integer,
  created_at   timestamptz not null default now()
);

create index if not exists run_photos_run_id_idx on public.run_photos (run_id, position);
create index if not exists run_photos_user_id_idx on public.run_photos (user_id);

alter table public.run_photos enable row level security;

drop policy if exists "run_photos readable to run viewers" on public.run_photos;
create policy "run_photos readable to run viewers" on public.run_photos
  for select to authenticated
  using (public.can_view_athlete(user_id));

drop policy if exists "run_photos owner insert" on public.run_photos;
create policy "run_photos owner insert" on public.run_photos
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.runs r
                where r.id = run_id and r.user_id = (select auth.uid()))
    and split_part(storage_path, '/', 1) = (select auth.uid())::text
    and split_part(thumb_path,   '/', 1) = (select auth.uid())::text
  );

drop policy if exists "run_photos owner update" on public.run_photos;
create policy "run_photos owner update" on public.run_photos
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "run_photos owner delete" on public.run_photos;
create policy "run_photos owner delete" on public.run_photos
  for delete to authenticated using (user_id = (select auth.uid()));

-- Hard cap: 5 photos per run (launch value; raise by editing this number).
create or replace function public.enforce_run_photo_cap()
returns trigger language plpgsql set search_path = '' as $$
begin
  if (select count(*) from public.run_photos where run_id = new.run_id) >= 5 then
    raise exception 'run_photo_cap' using errcode = 'P0001';
  end if;
  return new;
end $$;

drop trigger if exists run_photos_cap on public.run_photos;
create trigger run_photos_cap before insert on public.run_photos
  for each row execute function public.enforce_run_photo_cap();

-- Reorder in one statement: ids in display order.
create or replace function public.reorder_run_photos(p_run_id bigint, p_ids uuid[])
returns void language sql security invoker set search_path = '' as $$
  update public.run_photos p
     set position = o.ord - 1
    from unnest(p_ids) with ordinality as o(id, ord)
   where p.id = o.id and p.run_id = p_run_id and p.user_id = (select auth.uid());
$$;
```

`position` deliberately has no unique constraint. Reordering rewrites every position in one statement,
and a unique index would collide mid-update. Ties sort by `created_at`.

No `photo_count` column on `runs`: the feed batch query already returns the rows, so a denormalized
count would just be another thing to keep in sync.

### Local — SQLite v17 → **v18**

(v17 shipped in Phase 0: `runs.cloud_id` + `pending_cloud_deletes`.)

```sql
CREATE TABLE run_photos (
  id            TEXT PRIMARY KEY,      -- same uuid as the cloud row
  run_id        INTEGER NOT NULL,      -- local runs.id
  position      INTEGER NOT NULL,
  display_file  TEXT,                  -- app-docs path; null once evicted
  thumb_file    TEXT,
  width INTEGER, height INTEGER,
  state         TEXT NOT NULL,         -- 'pending' | 'uploaded' | 'pending_delete'
  attempts      INTEGER NOT NULL DEFAULT 0,
  created_at    TEXT NOT NULL
);
CREATE INDEX run_photos_run_idx ON run_photos(run_id);
```

Also add **`runs.cloud_id INTEGER`** (see Phase 0). `DatabaseService.deleteRun` must delete this run's
`run_photos` rows and files inside its existing transaction. Foreign keys aren't enforced, which is
the same reason it already deletes `best_efforts` by hand.

---

## 5. Storage bucket & policies

```sql
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('run-photos', 'run-photos', false, 1048576, array['image/jpeg'])   -- 1 MB ceiling
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Path: {uid}/{run_id}/{photo_id}[_t].jpg  →  (storage.foldername(name))[1] = owner uid
drop policy if exists "run-photos readable to run viewers" on storage.objects;
create policy "run-photos readable to run viewers" on storage.objects
  for select to authenticated
  using (bucket_id = 'run-photos'
         and public.can_view_athlete(((storage.foldername(name))[1])::uuid));

drop policy if exists "run-photos owner insert" on storage.objects;
create policy "run-photos owner insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'run-photos'
              and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "run-photos owner delete" on storage.objects;
create policy "run-photos owner delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'run-photos'
         and (storage.foldername(name))[1] = (select auth.uid())::text);
```

- No UPDATE policy. Objects are immutable because each photo gets a fresh uuid path, so CDN caches never go stale.
- The SELECT policy checks the owner folder through `can_view_athlete`, the same function as the rows.
  It's `security definer` and already fast, since it's used on every feed row.
- Signed-URL lifetime: **1 hour**. URLs are memoized per path in `RunPhotoService` so that scrolling
  doesn't mint new ones, and re-minted when they come within 5 minutes of expiry.

---

## 6. Flutter implementation

### New files
| File | Responsibility |
|---|---|
| `lib/models/run_photo.dart` | `RunPhoto` (id, position, local files?, storage paths?, w/h, state), `fromCloudRow`, `fromLocalRow` |
| `lib/utils/photo_processor.dart` | `Isolate.run`: decode → `img.bakeOrientation` → **clear `image.exif`** (in `package:image` 4.x, `encodeJpg` writes back whatever EXIF was decoded, GPS included) → resize 1600 / 480 → `encodeJpg`. Lives next to `AvatarCompressor` and follows its quality-stepping loop. |
| `lib/services/run_photo_service.dart` | Singleton like `CloudSyncService`: `addPhotos(localRunId, List<XFile>)`, `delete`, `reorder`, `pushPending()`, `photosForCloudRuns(List<int>)`, `signedUrls(paths)`, `deleteAllForUser()` |
| `lib/widgets/run_photos_strip.dart` | Thumbnail row plus an "Add photos" tile (summary + detail) |
| `lib/widgets/run_photos_editor_sheet.dart` | Owner-only: horizontal `ReorderableListView`, delete, add more, "5 max" counter |
| `lib/screens/run_photo_viewer_screen.dart` | Full-screen `PageView` + `InteractiveViewer` + `Hero`. For non-owners, an overflow menu with "Report" (Phase 4) |

### Picker call
```dart
final files = await ImagePicker().pickMultiImage(
  maxWidth: 2048, maxHeight: 2048, imageQuality: 90, // native downscale + forces JPEG on iOS
  limit: 5 - existingCount,                           // honoured by Android Photo Picker / iOS PHPicker
);
```
On Android, `limit` only takes effect with the Photo Picker enabled (`useAndroidPhotoPicker = true`,
set once in `main.dart`). On Android 16+ it's always used. Re-check the count after picking anyway,
because some older gallery apps ignore `limit`.

### Changes to existing code
| Where | Change |
|---|---|
| `database_service.dart` | v18 migration (`run_photos` table); `deleteRun` also clears photos and files (`cloud_id` + `markRunSynced(id, cloudId:)` already exist from Phase 0) |
| `cloud_sync_service.dart` `uploadRun` | Store the returned `cloudId` locally, then call `RunPhotoService.instance.pushPending(runId)` after telemetry. Add `deleteCloudRun(RunRecord)` (Phase 0). `deleteAllCloudRuns` calls `RunPhotoService.deleteAllForUser()` **first**. |
| `cloud_sync_service.dart` `refreshPendingRunCount` | Add pending photo count, so the Settings "not backed up" indicator is honest |
| `run_screen_summary.dart` | `_buildPhotosCard()` under the title field: optional, skippable, never blocks Done. Uses `_savedRunRecord()` to get the local id. Processing starts as soon as photos are picked; upload happens in the background after Done. |
| `activity_detail_screen.dart` | `_photosCard(c)` between `_summaryGrid` and the shoe/route cards. Owner gets an "Edit photos" action. Own runs read local files, falling back to cloud rows via `_resolveRunId()` (fresh device after restore). |
| `activity_telemetry.dart` `ActivityDetail` | `final List<RunPhoto> photos` (+ `fromFeedRun` / `fromRunRecord` plumbing) |
| `feed_run.dart` | `final List<RunPhoto> photos` |
| `social_service.dart` `FeedStore` | `photosFor(List<int> runIds)`: one `select id, run_id, thumb_path, storage_path, position, width, height … in(run_id) order(position)`, same shape as `commentCountsFor`. Then one `createSignedUrls(thumbPaths, 3600)`. Fake store in tests gets the same method. |
| `feed_screen.dart` `RunFeedCard` | Replace `_map(points)` with `_mediaCarousel(points, run.photos)`: cover photo first, then the other photos, then the map as the final slide; dots + "1/4" chip. No photos means today's map, unchanged. |
| `run_share_card.dart` | (Phase 4) offer the run's photos as backgrounds alongside the existing gallery pick |
| `analytics_service.dart` | `run_photos_added {count, source: summary|detail}`, `run_photo_upload_failed {reason}`, `run_photo_deleted`, `run_photos_reordered`, `feed_photo_opened` |

Theme: cards use `glassCardDecoration(c)` with a 10 px radius. Photo tiles use an 8 px radius and no
shadow. The "Add photos" tile is a `c.chartAccent` dashed border. No hardcoded colours.

---

## 7. Upload workflow & error handling

```
pick → process (isolate) → write files + SQLite rows (state=pending)    ← instant, offline-safe
   └─ UI shows local thumbnails immediately, with a small "uploading" badge

pushPending(runId):
  1. cloudId = runs.cloud_id ?? resolveCloudRunId(...)  → none? stop (run not synced yet; retried after uploadRun)
  2. for each pending photo, in position order, max 2 concurrent:
       uploadBinary(thumb), uploadBinary(display)   [upsert:false; 409 "already exists" = success]
       upsert run_photos row on id                 [idempotent]
       state = uploaded; attempts = 0
  3. for each pending_delete: storage.remove([display, thumb]) → delete row → delete local files + row
  4. dirty order? → rpc reorder_run_photos(cloudId, ids)
```

Triggers: right after `uploadRun` succeeds, in the same places `syncPendingRuns()` already runs
(`home_screen.dart:779`, Settings), and when the editor sheet closes.

| Failure | Handling |
|---|---|
| Offline / timeout | Leave `pending` and retry on the next trigger. Back off by `attempts`; after 5 failures stop auto-retrying and show "Tap to retry" on the tile |
| Run not in cloud yet | Not an error: photos wait for `uploadRun` |
| Image can't be decoded (exotic HEIC/RAW) | Skip that file with an inline message ("1 photo couldn't be added"). The rest continue. |
| Cap trigger `run_photo_cap` | Delete the orphan object, mark the local photo failed, show "Up to 5 photos per run" |
| Upload succeeded, row insert failed | Retry the row on the next push (the object path is deterministic). The orphan sweep catches permanent failures. |
| Signed in as nobody | Photos stay local-only. That matches runs today. |
| Bucket/table not deployed (`PGRST205`, 404 bucket) | Quiet `debugPrint`, no Crashlytics. Mirrors `_uploadTelemetry`. |
| Everything else | `FirebaseCrashlytics.recordError(..., reason: 'run photo upload failed')` |

**Orphan sweep:** a scheduled Edge Function (service role) using the same pg_cron pattern as
`sync-races-aims`. It runs weekly, lists objects older than 24 h in `run-photos` with no matching
`run_photos` row, and removes them. This catches the gaps the client can't: killed mid-delete,
account deleted from another device, and so on.

---

## 8. Performance & storage cost

- **Sizes:** ~300 KB display + ~45 KB thumb ≈ **350 KB per photo**. 1 GB (free plan) ≈ 3,000 photos.
  100 GB (Pro) ≈ 300k photos.
- **Feed loads thumbnails only.** One full-width cover at 480 px looks soft on 3× phones, so the feed cover
  uses `storage_path` for the first slide only and thumbs for the rest. Budget is about 0.3 MB per card with photos.
- **Decode cost:** always pass `memCacheWidth` / `cacheWidth` set to the rendered pixel width (`run_share_card.dart:602`
  already does this). Without it, a 1600 px JPEG decodes to ~10 MB of RAM per tile.
- **Disk cache** (`cached_network_image`, `cacheKey = storage path`, 30-day stale period). Paths never change,
  so cached copies never go stale.
- **Processing:** run in `Isolate.run`, one photo at a time, so a multi-photo pick never janks the summary screen.
  Native pre-downscale to 2048 px keeps each decode around 200–400 ms on mid-range Android.
- **Local disk:** keep local display files for 30 days after upload, then evict and fall back to the cloud.
  Thumbs are kept.
- **Egress:** 1,000 daily users × ~30 thumbnails/day × 45 KB ≈ 1.4 GB/day ≈ 40 GB/month before caching.
  That's above the free plan's ~5 GB and well inside Pro's allowance. Sources on exact Pro egress
  allowances and overage prices conflict ([Supabase pricing](https://supabase.com/pricing.md),
  [third-party summary](https://www.jetadmin.io/blog/supabase-pricing-2026-guide-to-plans-limits-and-real-world-costs/)).
  **Check the live pricing page before launch.**

---

## 9. Security & privacy checklist

- [ ] EXIF (GPS, device, timestamp) stripped on device before upload. Covered by a unit test that encodes a fixture with GPS EXIF and asserts it's gone.
- [ ] Bucket private, 1 MB limit, `image/jpeg` only.
- [ ] Row and object reads both gated by `can_view_athlete`. Flipping a profile to private hides photos immediately; URLs already minted die within the hour.
- [ ] Writes restricted to the `{auth.uid()}/` folder; row insert requires owning the run.
- [ ] Run delete removes photos (Phase 0); account delete removes objects; orphan sweep.
- [ ] Report path for photos (Phase 4), needed for App Store 1.2.
- [ ] `get_advisors` security check after the migration is pushed. Read-only; schema changes only via `supabase migration new` + `db push`.

---

## 10. Phased plan

**Phase 0: prerequisites (blocks the feature)**
1. **Done 2026-11-09.** `runs.cloud_id` in SQLite (v17), written by `uploadRun` and restore, backfilled lazily via `CloudSyncService.cloudIdFor`. `_resolveRunId` and every `updateRun*` read it first.
2. **Done 2026-11-09.** `CloudSyncService.deleteRun` (local delete + queued cloud delete in `pending_cloud_deletes`, pushed immediately and on every sync; restore skips queued rows) wired into every user-facing delete caller (You, History, Run detail, watch import, summary Discard). This fixes deleted runs staying in friends' feeds, a bug that exists today.
3. Tests: cloud-delete wiring, cloud_id round-trip.

**Phase 1: backend + upload pipeline (no UI)**

> **Built 2026-11-09, uncommitted, not pushed to any database.** Migration `20261109095354_run_photos.sql`; `RunPhoto`, `PhotoProcessor`, `RunPhotoService` (+ `RunPhotoRemote`); SQLite v18; hooks in `CloudSyncService` (`pushRunPhotos`, cloud-object cleanup before run/account delete) and Settings. The local table also stores `storage_path`/`thumb_path`/`order_synced` (needed for deletes and reorders). Photo states: pending / uploaded / pending_delete / rejected.
1. Migration: `run_photos` table, cap trigger, reorder RPC, bucket + storage policies. Push to staging first (`supabase/staging/`).
2. `RunPhoto` model, `PhotoProcessor` (+ EXIF-strip test), SQLite outbox, `RunPhotoService.pushPending` + delete + reorder.
3. Hook into `uploadRun` / `syncPendingRuns` / `deleteAllCloudRuns`.
4. Unit tests with a fake storage store, same approach as `FeedStore`.

**Phase 2: owner UI**

> **Built 2026-11-09, uncommitted; migration on staging only (2026-11-09).** `RunPhotosSection` (`lib/widgets/run_photos_section.dart`) on the summary (after the stats card) and activity detail (after the summary grid); `RunPhotosEditorSheet`; `RunPhotoViewerScreen`; `RunPhotoService.hydrateFromCloud` (own run on a fresh phone becomes editable); analytics `run_photos_added/run_photo_deleted/run_photos_reordered/run_photo_opened`; Dev Launcher → "Run photos (latest run)". Feed-opened detail already shows read-only cloud photos; the feed card carousel is Phase 3.
1. Summary photos card (pick → local thumbnails → background upload).
2. Activity detail photos card, editor sheet (reorder/delete/add), full-screen viewer.
3. Analytics events. Hand back for device eyeballing (Dev Launcher entry for the editor sheet).

**Phase 3: social feed**

> **Built 2026-11-09, uncommitted.** `SocialService` loads each feed page's photos in one query (in parallel with the counts) and pre-signs them in one batch; `FeedRun.photos`; `FeedMediaCarousel` (photos first, map last, counter + dots, re-signs on page change); `cached_network_image` 3.4.1 keyed by storage path via `cloudPhotoImage()` (test seam `cloudPhotoImageFactory`). Design change before Phase 3: dashed "Add your photos" upload box, no Cover badge.
1. `FeedStore.photosFor` + signed-URL batch; `FeedRun.photos`; `ActivityDetail.fromFeedRun` photos.
2. `RunFeedCard` media carousel; add `cached_network_image`.
3. Widget tests: card with 0 / 1 / 5 photos, private-athlete photos absent.

**Phase 4: hardening & extras**

> **Built 2026-11-09, uncommitted, not pushed or deployed.** Report photo (viewer ⋯ menu on friends' photos → reason → `content_reports`, migration `20261109114613_content_reports.sql`; table also accepts comments, comment UI not built). Orphan sweep Edge Function `sweep-run-photos` + weekly cron `20261109114404_schedule_run_photo_sweep.sql` (needs Vault `run_photo_sweep_secret` + function secret `RUN_PHOTO_SWEEP_SECRET`; 100 s budget, deletes per folder, shuffled user order). Share card "Your photo" offers the run's own photos first (own runs only). Map-vs-cover toggle dropped (no cover concept).
1. Report-photo flow (`content_reports` table + viewer menu), which also covers comments.
2. Orphan-sweep Edge Function + cron.
3. Share-card integration (run photo as background).
4. Optional: let the user choose whether the map or the cover photo leads the feed card.

**Orphan sweep (item 2)**: Edge Function `sweep-run-photos`, scheduled weekly by pg_cron (`sweep-run-photos-weekly`, Sundays 03:30 UTC, migration `schedule_run_photo_sweep`).
It walks the `run-photos` bucket and removes objects not referenced by `run_photos.storage_path`/`thumb_path` and older than 24 h (in-flight uploads are safe). Capped at ~20k objects per run (`truncated: true`).
Auth: `x-worker-secret` header; needs Vault secret `run_photo_sweep_secret` and function secret `RUN_PHOTO_SWEEP_SECRET` (same value), plus `[functions.sweep-run-photos] verify_jwt = false` in `config.toml`.
Dry run: `curl -X POST -H "x-worker-secret: $SECRET" "<functions-url>/sweep-run-photos?dry_run=1"` returns `{scanned, orphans, removed, dry_run}` without deleting.
On staging, `select cron.unschedule('sweep-run-photos-weekly');` (it would call production).

---

## 11. Things deliberately not done

- No video.
- No Supabase Image Transformations (Pro-only, billed per origin image).
- No public bucket.
- No `photo_count` / `cover_url` denormalized onto `runs`.
- No new state-management or upload framework.
- No background upload worker (`workmanager`): retry on launch/resume matches how runs already sync.
- No camera capture in v1 (gallery only, per the brief). Adding `ImageSource.camera` later is one line,
  plus `NSCameraUsageDescription`.
