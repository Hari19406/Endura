# UI/UX Audit — Plan Overview Screen ("Your Plan")

Date: 2026-11-24
Files: `lib/screens/plan_overview_screen.dart` (`_WeekCard`, `_WeekStatsRow`, `_DayCircle`, `MaterializedWeekStrip`, `_ProjectedDayStrip`, `_DayDetailSheet`), `RestartPlanBanner`
Opened from: Home THIS WEEK card / "View plan ›".
Method: code walk-through of every icon, tap target and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| ← Back | pop | OK |
| Auto-scroll to current week | on open | Works |
| Week card header ("WEEK N · THIS WEEK", dates, phase, km) | info | OK |
| Locked week card (lock icon) | → full Paywall | Works |
| Locked day circle | → Unlock bottom sheet | Works (different from card tap) |
| Day circle: ✓ done / ⏭ skipped / – rest / ring = today | → Pre-Run Briefing or day-detail sheet | Works; 30px, 8px labels |
| Day circle before plan start | disabled | OK |
| Day tap while plan still loading | snackbar + retry | Works |
| Day detail sheet (COMPLETED / SKIPPED / MISSED / REST DAY / SCHEDULED) | info | OK |
| Restart plan banner (when behind schedule) | restart from today | Works |

## P1 — Accessibility

1. **Day circles fail accessibility** (shared with Home week strip)
   - Problem: 30px `GestureDetector` targets, 8px intent/distance labels, no Semantics — status is shown only by icon/colour.
   - Fix: 44px hit area, ≥11px labels, Semantics like "Thursday, Long run 14 km, missed".

## P2 — UX Gaps

2. **No legend** — colours (Easy/Tempo/Interval/Long/Rest) and ✓ / ⏭ / – / ring meanings are never explained; add a small legend at the top.
3. **Two different paywalls for the same lock** — tapping a locked week card opens the full Paywall, tapping a locked day opens the Unlock sheet. Pick one.
4. **No plan summary header** — no race name, race date / days to go, current phase or progress (e.g. "Week 6 of 16"). Add a compact header card.
5. **No way to manage the plan from here** — Manage Plan lives only on Home; add a ⋯ / Manage action in the app bar.
6. **No "jump to this week" after scrolling** — auto-scroll happens once on open; add a "Today" button when the current week is off-screen.
7. **Silent loading** — while the plan data loads, day dots just don't respond (snackbar only on tap); show a subtle loading state on the strips.

## Fix status (2026-11-28)

All 7 handled. Not committed, not device-checked.
1. Day circles — fixed with Home (shared `_DayCircle`).
2. Legend under the summary: Easy/Tempo/Intervals/Long/Rest colours + ✓ Done, ⏭ Skipped, – Missed, ring = Today.
3. Locked week card now opens the same Unlock sheet as a locked day (analytics `locked_week_tapped` kept).
4. Summary card: "10K plan", countdown + race date (fitness: "Plan ends …"), "Week N of M · Phase" + progress bar; not-started / finished states.
5. App-bar Manage → ManagePlanScreen; removed → overview pops `true` → Home `_clearPlanFromScreen()` (extracted from `_openManagePlan`).
6. "This week" pill when the current week card is off screen.
7. Thin loading bar while the stored plan loads.
Also: week-card "Workouts / Distance" row made Flexible (overflowed at large text sizes).
