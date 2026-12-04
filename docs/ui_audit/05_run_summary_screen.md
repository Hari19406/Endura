# UI/UX Audit — Run Summary Screen

Date: 2026-11-24
Files: `lib/screens/run_screen_summary.dart` (shown after Finish on the Run screen)
Method: code walk-through of every icon, tap target and state (no device run).

## Fix status (2026-11-28)
- All 10 fixed in code, not device-checked, not committed.
- With the Run screen pass: #1 acts on saved run id only, #2 Not saved + Retry, #5 Done spinner / no double tap, #10 Discard errors shown.
- This pass: #3 back/swipe acts like Done (PopScope; unrated → "Leave without rating?"), #4 effort picker 2×5 rows of 48px targets, 16px numbers, Semantics "Effort 6, Hard", #6 Skip link (run kept, RPE null → no RPE writes, engine gets rpe null), #7 map/title/stats show at once, data cards show grey placeholders, #8 AmbientScaffold + 28px heroGradient Done pill, #9 all 8–11px text raised to 12px.
- Tests: test/screens/run_summary_screen_test.dart (3).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| Route map | → full-screen map | Works |
| "Run / Workout complete" + editable title | title saved on Done | Works (see P1 #1) |
| Share icon | share-card sheet (+ photos) | Works |
| "Linked to plan" chip (calendar ✓) | info | OK |
| Stats card (distance, total time, this week, pace trend) | info | 10px labels |
| Photos section | add / view photos once saved | Works |
| Pace card (avg vs target range track) | info | 10px labels |
| "How did it feel?" RPE 1–10 circles | select effort → feedback card | Works; tiny targets |
| Feedback card / Next workout card | info | OK |
| "Done" (disabled → "Rate your effort to continue") | save RPE + title, update plan engine, go Home | Works; no loading state |
| "Discard activity" | confirm → delete → back | See P1 #1 |
| System back / swipe | — | Not handled |

## P1 — Bugs / Data Safety

1. **Discard / title / RPE can hit the wrong run**
   - Problem: `_discardRun`, `_persistTitle` and RPE saving all act on "newest run in the DB" with no check that it's *this* run. If this run's save failed, Discard deletes the **previous** run, and the title/RPE overwrite it. (`_savedRunRecord` already does the 5-second timestamp check — the others don't use it.)
   - Fix: route all three through `_savedRunRecord()` / `_savedRunId`; do nothing if it's null.

2. **Save failure is invisible** (pairs with Run screen P1 #1)
   - Problem: if the run didn't save, the summary still says "Run complete" and Done/Share work as normal; summary-data errors fall back to empty data silently.
   - Fix: show a "Not saved — Retry" banner when `_savedRunId` stays null.

3. **Back gesture skips Done / Discard**
   - Problem: no `PopScope`. Android back / iOS swipe leaves the summary without saving RPE, title, or updating the plan engine, and without resetting the Run screen.
   - Fix: block back (or treat it as Done with a confirm).

4. **RPE picker fails accessibility**
   - Problem: effort circles are 27×27 `GestureDetector`s with 10px numbers (8px badge) and no Semantics — hard to tap after a run, unreadable by screen readers.
   - Fix: ≥44px targets, ≥12px text, Semantics "Effort 6, Hard".

## P2 — UX Gaps

5. **Done has no loading state** — it awaits title/RPE/engine work with no spinner; a second tap can fire `onDone` twice. Disable + spinner while finishing.
6. **RPE is forced** — Done is disabled until effort is rated; tired users have no "Skip". Add a skip (engine already handles free runs without RPE).
7. **Loading is a bare full-screen spinner** — show the map + stats skeleton instead.
8. **Off-system background** — plain `Scaffold` with `c.background`, not `AmbientScaffold`; Done button is a 14px-radius box, not the 28px `heroGradient` pill.
9. **Small text** — 8 / 10 / 11px labels in stats, pace and RPE cards; floor at 11–12px.
10. **Discard errors swallowed** — if delete fails the user is told nothing and leaves; show an error and stay.
