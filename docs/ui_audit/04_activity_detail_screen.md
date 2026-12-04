# UI/UX Audit — Activity Detail Screen

Date: 2026-11-24
Files: `lib/screens/activity_detail_screen.dart` (opened from Feed, You/History, Pre-Run Briefing, Best Efforts, Watch Import)
Method: code walk-through of every icon, tap target and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| ← Back | pop | OK |
| Trash (own runs) | confirm dialog → delete → pop | Works; prominent destructive icon |
| Pencil (own, editable) | → Edit Activity → refreshes fields | Works |
| Flag (own, not editable) | mark / unmark race + snackbar | Works; failure silent |
| Share (header) | branded share-card sheet | Works; duplicated below |
| Avatar + name | not tappable | Can't open profile |
| Source chip (watch icon) | info | OK |
| Place (map pin) / description / private notes (lock) / visibility note (eye) | info | OK |
| Summary grid (Distance, Pace, Time, Elev, Calories, Avg HR) | info | 9px labels |
| Photos section | read-only view | OK |
| Shoe card › | shoe picker sheet (✓ selected) | Works |
| Route map + expand hint | → full-screen map | Works; no-route state is blank icon |
| React (fire) / Comment / Share pills | toggle / comments sheet / share | Works; icon ≠ Feed |
| Matched runs, Splits, Split strategy, Best efforts, GAP, Effort chart (toggle chips), Pace, Pace zones, Elevation, HR zones (expand caret), Cadence | charts | Work; tiny text |

## P1 — Bugs / Trust / Accessibility

1. **Text far below readable size**
   - Problem: 23 text styles under 11px (labels at 8.5 / 9 / 9.5 / 10 / 10.5px) across summary grid and every chart.
   - Fix: floor of 11px for labels/axes, 12px+ for values; check with large text scale.

2. **Reaction is inconsistent with Feed and has no "on" state**
   - Problem: Feed uses a heart (filled when reacted); here it's a fire icon and both states use the same outline icon (only colour changes — colour-only state).
   - Fix: same icon as Feed, filled when reacted.

3. **Other people's runs have no Report / Block option**
   - Problem: opened from Feed, a friend's activity offers no ⋯ menu — no way to report or block (app-store requirement for user content).
   - Fix: ⋯ menu for non-owned runs: View profile, Report, Block/Mute.

## P2 — UX Gaps

4. **Delete is a top-level icon beside Edit** — easy mis-tap on a permanent action. Move Delete into a ⋯ menu or the Edit screen.
5. **Avatar / name not tappable** — Feed opens the profile from here; Activity detail doesn't. Make the header tap → profile.
6. **Share appears twice** (header + social bar) — keep one.
7. **Silent failures** — Mark-as-race returns with no message if the DB write fails; delete has no error handling if `onDelete` throws.
8. **Very long single scroll** — up to ~15 cards with no grouping. Add sections (Overview / Splits / Analysis) or collapsible cards.
9. **No-route state is a faded map icon with no text** — treadmill/watch imports show a blank box. Say "No GPS route for this run".
10. **Dead code** — `run_detail_screen.dart` (1,186 lines) is only referenced by itself and the Dev Launcher; remove or confirm it's still needed.

## Fix status (2026-11-28)

All 10 fixed. Not committed, not device-checked.
1. All 23 text styles under 11px raised to 11px (check summary grid / chart axes on device).
2. Reaction = Feed's heart, filled when reacted.
3. Others' runs (Feed, `runIdIsCloud` + different `athleteId`): ⋯ → View profile / Report activity (shared `lib/widgets/report_run_sheet.dart`, Feed uses it too). Block/mute still deferred with Feed #5.
4. Delete moved from the app bar into ⋯ ("Delete run", confirm dialog kept).
5. Others' avatar + name → AthleteProfileScreen.
6. Duplicate Share pill removed; app-bar Share stays.
7. Mark-as-race and Delete failures show a snackbar; delete stays on screen.
8. Section headings OVERVIEW · SPLITS · ANALYSIS (each only when it has cards).
9. No route → "No GPS route for this run" + "Treadmill and some watch runs have no map."
10. `lib/screens/run_detail_screen.dart` deleted (nothing referenced it).
