# 34 — Small widgets, screen 7: Run (+ Run summary)

Date: 2026-12-11. Not committed.

Widgets: target_pace_indicator, workout_step_hud, run_title_field, map_attribution, RPE row + photo report sheet on Run summary/viewer.

## Found and fixed
- Target pace indicator: status badge ("TOO SLOW") and free-run row overflowed at 2x; the "TARGET" caption was 9px → 11px; "No target pace" used the faint token → readable token. Test: target_pace_large_text_test.dart.
- Run summary effort row: "Skipped. Tap a number to rate after all." overflowed → wraps.
- Photo viewer "Report photo" sheet overflowed on short screens at large text → scrolls.
- Map credit text 10px → 11px.

## Clean at 2x
Step HUD, run title field, run summary and celebration tests.
