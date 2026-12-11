# UI/UX Audit — Best Efforts

Date: 2026-12-09 (ui-ux-pro-max checklist + 1.5x / 2x text run on a 375 px phone)
Files: `lib/screens/best_efforts_detail_screen.dart`
Opened from: You tab.

## Every control checked
| Element | Action | Status |
|---|---|---|
| Distance tabs (400m … Marathon) | switch list | Works; race bug (P1 #2) |
| Rows (rank, time, pace, date) | open the run | Works; no feedback while opening |
| Empty state | text only | No guidance |
| Back | leave | Works |

## P1 — Bugs
1. **Load errors hang the screen** — no error handling: a failed read leaves the spinner forever, with no Retry.
2. **Wrong list under a tab** — switch tabs quickly and a slower earlier load lands last: the 10K tab can show the 5K list (reproduced in a test).
3. **Opening a run is silent and slow** — four reads happen before the run opens, with no feedback; tapping twice opens it twice; a missing run just does nothing.
4. **"Today / Yesterday" use elapsed hours, not calendar days** — a run from 11 pm last night shows "Today" at 8 am.
5. **Overflow at 2x text** — the row's date overflows (fine at 1.5x).

## P2 — UX gaps
6. **Dates are `d/m/y`** — ambiguous (3/1/2026), ignores the phone's format.
7. **Rows aren't announced as buttons** and read as separate scraps; no ripple.
8. **Empty state doesn't say how to get one** ("Run 5 km or more to record a 5K") and has no next step.
9. **Last row can sit under the gesture bar** (no bottom inset).
10. **Spinner on load** instead of row placeholders.

## Fix status
All 10 fixed 2026-12-09. Not committed, not device-checked.
1. Failed load: "Couldn't load your 5K efforts." + Try again.
2. A load counter keeps a slow earlier tab from replacing the current one (tested).
3. Opening a run is guarded against double taps; a missing run or a failed read shows a message.
4-6. Dates are calendar days ("Yesterday"), older ones use the phone's format ("Jan 3, 2026"); the date no longer overflows at 2x text.
7. Rows are Tappables announced "Rank 1, 25:00, 5:00 /km pace, Today. Open run".
8. Empty state explains: any run that covers the distance counts.
9. Bottom inset on the list. 10. Row placeholders instead of a spinner.
