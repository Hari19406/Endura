# UI/UX Audit — Run photo viewer

Date: 2026-12-09 (ui-ux-pro-max checklist; code walk-through, no device run)
Files: `lib/screens/run_photo_viewer_screen.dart`, openers in `lib/screens/feed_screen.dart` and `lib/widgets/run_photos_section.dart`
Opened from: a Feed card's photos, and the photos card on your own run.

## Every control checked
| Element | Action | Status |
|---|---|---|
| Close (x) | leave | Works; 48 px |
| Swipe left / right | previous / next photo | Works; swipe is the only way |
| Pinch | zoom to 4x | Works; no double-tap zoom |
| "2 / 5" counter | shows position | Works; hard to read on bright photos |
| ⋯ "More" (others' photos) | opens the report reasons | Works; label says "More" |
| Report sheet | picks a reason, files a report | Works |

## P1 — Bugs
1. **Opening from the Feed is silent and can fail** — tapping a photo first fetches signed links with no feedback and no error handling, so it looks dead for a moment, a double tap opens two viewers, and a failure is unhandled.
2. **Photos have no description for screen readers**, and paging is swipe-only (no button or action to go next / previous).

## P2 — UX gaps
3. **No double-tap to zoom, no swipe-down to close** (the two things a photo gallery is expected to do).
4. **The counter and buttons sit straight on the photo** — white on a bright sky is unreadable; no scrim.
5. **The ⋯ button is labelled "More" but only reports**; call it "Report photo".
6. **No loading cue** while a full photo loads when there's no thumbnail, and a broken photo shows an icon with no words.

## Fix status
All 6 fixed 2026-12-09. Not committed, not device-checked.
1. Feed: opening a photo shows a spinner over it, ignores double taps and shows "Couldn't open the photo. Try again." on failure (not widget-tested: the Feed card uses the real photo service).
2. Each photo is announced "Photo 2 of 5"; Next / Previous photo actions for screen readers.
3. Double-tap zooms to 2.5x and back; a quick swipe down (not zoomed) closes.
4. A dark scrim behind the buttons and counter.
5. The ⋯ button says "Report photo".
6. Spinner when a photo has no thumbnail while loading; "Couldn't load this photo." or "This photo isn't available." instead of a bare icon.
