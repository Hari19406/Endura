# 30 — Small widgets, screen 3: Activity detail

Date: 2026-12-11. Not committed.

Widgets: matched_run_card, split_strategy_card, best_effort_rank_badge, route_map_preview + route_endpoint_markers, run_photos_section + editor sheet, run_share_card + share_card_painters, run_comments_sheet, report_run_sheet, cheer_summary, effort chart readout (in the screen).

## Found at 2x text and fixed
- **Share cards followed the phone's text size**: an exported image changed with each user's accessibility setting (receipt, ticket, strips… overflowed). `RunShareCard` now locks `TextScaler.noScaling`; regression test added.
- "Change layout" pill overflowed → text flexes.
- Effort chart readout (pace/HR/elev) clipped in a fixed 38px box → grows (min 38).
- Report sheet (also used on Feed/Athlete profile/comments) overflowed on short screens at large text → scrolls.

## Clean at 2x
matched run card, split strategy, photos section, route map preview, comments sheet.

## Note
2 activity_detail_screen tests fail only under the 2x probe (control scrolled off-screen), not app bugs.
