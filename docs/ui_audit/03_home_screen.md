# UI/UX Audit — Home Screen

Date: 2026-11-24
Files: `lib/screens/home_screen.dart` + children: `PlanAdaptationCard`, `PlanCompleteCard` (plan_complete_screen.dart), `BuildPlanHeroCard` / `CoachPrinciplesCard`, `PreviousPlansSection`, `CoachingInsightCard`, `MaterializedWeekStrip` / `_DayCircle` (plan_overview_screen.dart)
Method: code walk-through of every icon, tap target and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| Header greeting + "date • N days to race" | — | OK |
| Bell icon | → Notifications | Works; no unread badge |
| Weather chip (sun/cloud/drop/snow/fog + °C) | not tappable | Always °C |
| Workout card: intent chip (EASY / QUALITY / ENDURANCE / REST / DONE) | — | OK |
| "View Workout" (gradient) | → pre-run check → Pre-Run Briefing → Run tab | Works; small target |
| "View" (completed day) | → briefing | Text-only target |
| Locked card "Unlock Workout" | → Paywall | Works; off-style CTA |
| Rest day card | no button | OK |
| Adaptation card: "Review & Accept" / "Dismiss" | save plan / hide | Works; Dismiss has no undo |
| Plan complete: "Start your next plan" / "I need a break — remind me in 2 weeks" | short onboarding / snooze + snackbar | Works; text-link target |
| No plan: "Start my new plan" | → onboarding | Works |
| Previous plans: expand toggle / row tap | expand / plan detail | Works |
| "Manage Plan ›" | → Manage Plan | Works; tiny target |
| THIS WEEK card / "View plan ›" | → Plan Overview | Works |
| Day circles in week strip | → briefing / rest sheet / unlock sheet (week 3+) | Works; too small |
| Coach Insight "See why" toggle | expand | Works |
| Pull to refresh | reload + cloud restore | Works |

## P1 — Bugs / Trust / Accessibility

1. **No error state — failed load can look like "no plan"**
   - Problem: `loadData` catches everything and only logs. If plan memory fails to load, `_engineMemory` stays null and Home shows the "Build your plan" hero to a user who already has a plan.
   - Fix: track a load error; show "Couldn't load your plan" + Retry instead of the empty state.

2. **Today's workout can be a dead end**
   - Problem: if `_coachMessage` is null, `onTap` is null — the "View Workout" button disappears and the card itself isn't tappable, so there's no way to open today's workout.
   - Fix: make the whole card tappable and always offer a path (fallback briefing, or "Open plan").

3. **Week-strip days fail accessibility**
   - Problem: day circles are 30px (`GestureDetector`), labels are 8px, and there are no Semantics labels — screen readers can't tell day / workout / status.
   - Fix: 44px hit area per day, labels ≥11px, Semantics like "Wednesday, Tempo 6 km, completed".

## P2 — UX Gaps

4. **Small tap targets** — "View" (bare text), "View Workout" (~37px tall), "Manage Plan ›" (shrink-wrapped, ~16px), "remind me in 2 weeks" (text link). All should be ≥44px.
5. **Inconsistent CTAs** — locked "Unlock Workout" uses `c.accent` 12px box; "View Workout" is a 12px gradient box; rule is the 28px `heroGradient` pill. Gradient buttons hardcode `Colors.white` text instead of `c.onAccent`.
6. **Loading is a bare spinner** — Feed has a skeleton; Home should too (workout card + week strip shapes).
7. **Weather chip** — always °C (ignores miles/imperial users), not tappable, and gives no run advice. Respect units; tap → briefing weather.
8. **No unread badge on the bell** (same as Feed).
9. **Adaptation "Dismiss" has no undo** — one tap permanently hides the suggestion for that range; add an Undo snackbar.
10. **Unverifiable claim** — "Built by expert coaches" in `CoachPrinciplesCard`; the plan is algorithmic. Reword (e.g. "Built on proven coaching principles") unless backed by real coaches.

## Fix status (2026-11-28)

All 10 fixed. Not committed, not device-checked.
1. Loading timing (from UX research — NN/g 10 s attention limit, ~10–15 s timeout-to-error guidance, OkHttp 10 s default): network steps run in parallel under one 10 s limit (was 3×8 s in a row, ~24 s offline); loading shapes stay up; "Still loading… this is taking longer than usual." at 8 s; a failure with no plan on screen retries quietly every 2 s; at 15 s (or if the load hangs) → "Couldn't load your plan" / "Check your internet connection and try again." + Try again (fresh 15 s). With a plan on screen a failed refresh only shows a snackbar.
2. Whole workout card is tappable; no workout details → button reads "Open plan" and opens the plan.
3. Week-strip day = whole column is the tap target (≥44px tall; width is 1/7 of the card, ~40px on small phones), labels 11px (scale down to fit), one spoken label per day.
4. "View" / "View Workout" / "Manage Plan" / "remind me in 2 weeks" ≥44px; adaptation buttons 44px.
5. "View Workout" + "Unlock Workout" = 28px heroGradient pills, `c.onAccent` text.
6. First load shows workout-card + week-strip placeholders, not a spinner.
7. Weather: new Settings → Units "Show temperature in °F" switch (`lib/utils/temperature_unit.dart`, pref `temperature_unit`), separate from km/miles; also used on the briefing and History. Chip taps through to today's briefing (not when locked / rest).
8. Bell shows the follow-request dot (same as Feed).
9. Dismiss → "Suggestion dismissed." snackbar with Undo.
10. "Built by expert coaches" → "Built on proven coaching principles".
