# 31 — Small widgets, screen 4: Feed

Date: 2026-12-11. Not committed.

Widgets: feed_media_carousel, cheer_summary (+ cheers sheet), route_trace_painter, report_run_sheet (fixed in audit 30), run_comments_sheet (fixed in audit 27), RunFeedCard.

## 2x text probe
All feed tests (photos, reactions, redesign, navigation) show no overflow. 1 test fails only under the probe (control off-screen).

## Fixed
- Cheer line "You and 2 others cheered" was cut to one line with "…" at large text → two lines.
- Tapping a feed photo (opens the viewer) is now announced as a button.

## Clean
Carousel dots/counter, route trace painter, card chips.
