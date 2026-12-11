# UI/UX Audit — Milestones

Date: 2026-12-09 (ui-ux-pro-max checklist + 1.5x / 2x text run on a 375 px phone)
Files: `lib/screens/milestones_screen.dart`, `lib/widgets/achievement_tile.dart`, `lib/engines/achievement_engine.dart`
Opened from: You tab → Milestones "See all" (only when there are more than 3).

## Every control checked
| Element | Action | Status |
|---|---|---|
| Back | leave | Works |
| Achievement tiles | read only (title, tier, description, date) | Works; read out in pieces |
| List | earned milestones, highest tier then newest | Works |

## P1 — Bugs
1. **"Earned today / yesterday" counts 24-hour blocks, not days** — a run from 11 pm last night shows "Earned today" the next morning.
2. **Tier badge text is 10 px** (11 is our floor) and fixed light colours in dark mode are fine, but the tier is only in that tiny badge.

## P2 — UX gaps
3. **Nothing says what's next** — only earned milestones show; no progress toward the next one ("42 of 50 km"). The code notes this as planned.
4. **Text ignores the km / mi setting** ("Ran a total of 50 km!", "First 5K").
5. **Each tile is read out as four separate pieces** instead of one item ("Half marathon hero, Gold, …, earned 3 Jan 2026").
6. **No empty state** — a blank screen if reached with nothing earned.
7. **No count in the header** ("7 earned"), and no bottom inset on the list.
8. **Month names are hard-coded English**, not the phone's format.
9. **Tile borders are nearly invisible** (tile colour equals the page).

Text size: fine at 1.5x and 2x.

## Fix status
All 9 fixed 2026-12-09. Not committed, not device-checked.
1-2. "Earned today / yesterday" count calendar days; dates use the phone's format ("Earned Jan 3, 2026"); tier badge 11 px.
3. New "UP NEXT" section (up to 3, nearest first): next total distance, next run count, next race distance by your longest run, with a progress bar (`AchievementEngine.upcoming`). A new runner sees "First steps".
4. Distances and paces in the text follow km / mi (`localizeAchievementText`).
5. Each tile is announced as one item ("Half marathon hero, Gold. … Earned …").
6-7. Empty state ("Nothing earned yet. Finish a run to earn your first milestone."), "EARNED · N" header, bottom inset.
9. Tiles on the page are lifted cards (surface + visible border); inside the You card they keep the darker inset.
