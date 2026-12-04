# UI/UX Audit — Feed Screen

Date: 2026-11-24
Files: `lib/screens/feed_screen.dart`, `lib/widgets/feed_media_carousel.dart`, `SocialService.fetchFriendsFeed`
Method: code walk-through of every tap target and state (no device run).

## Fix status (2026-11-24)
- Fixed in code: #1 error state + Retry, #2 real Report (needs migration `20261124141558_content_reports_runs.sql` pushed), #3 own runs, #4 bell dot (follow requests), #6 full-screen photos, #7 image share card, #8 double-tap (photos only), stat labels 10→11px.
- Not done: #5 block / mute user (needs its own blocks table + feed/profile/comment filtering).
- Not device-checked yet.

## P1 — Bugs / Trust

1. **Error state never shows**
   - Problem: `fetchFriendsFeed` catches every error and returns `[]`, so a network failure shows the "Follow runners" empty state instead of "Couldn't load the feed".
   - Fix: let the loader throw (or return a failed result) on error; add a **Retry** button to the error message, not just "pull to refresh".

2. **Report activity does nothing**
   - Problem: ⋯ → Report only shows a "Thanks — we'll take a look" snackbar; nothing is sent.
   - Fix: wire it to a real report table (reuse the `reportPhoto` pattern in `run_photo_service.dart`), or hide the option until it's real.

3. **Own runs missing from feed**
   - Problem: feed only shows runs from people you follow; your own runs never appear.
   - Fix: include the signed-in user's runs in the feed query (most running apps do).

## P2 — UX Gaps

4. **No unread badge on the bell** — header looks the same with or without new notifications. Add an unread-count dot.
5. **No block / mute user** — ⋯ menu has no way to block or mute an athlete. App stores expect this for user-generated content.
6. **Photos don't open full-screen** — tapping a photo opens the whole activity. Add a full-screen photo viewer on photo tap.
7. **Share is plain text only** — use the existing share-card templates (image) instead of a text string.
8. **No double-tap to react** — standard social-feed gesture; add double-tap on the media/card to react.

## Follow-up (2026-11-28, user-reported)
- Stats row overflow ("15.1 km" by 0.39 px): `_StatCell.naturalWidth` now adds +2 px slack (value and unit were measured separately, slightly narrower than the laid-out Row).
- Cheers like Strava: `lib/widgets/cheer_summary.dart` — up to 3 overlapping faces + "You and 2 others cheered" / "Mira and 1 other cheered" / "Be the first to cheer"; tap → "Cheers" sheet (`showCheersSheet`) listing everyone, each opening their profile. Data: `SocialService.recentReactorsFor` (batched per feed page, `FeedRun.recentReactors`) and `reactorsOf(runId)`; profiles via public_profiles. Same row on Activity detail (loaded only when count > 0). Wording "reacted" → "cheered" (tooltips Cheer / Remove cheer).
