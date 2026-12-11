# UI/UX Audit — Health Connect / Apple Health import

Date: 2026-12-09 (ui-ux-pro-max checklist + 1.5x / 2x text run on the not-connected state)
Files: `lib/screens/watch_import_screen.dart` (the History tab card `watch_import_card.dart` shares the same import code)
Opened from: Settings and the History tab card.

## Every control checked
| Element | Action | Status |
|---|---|---|
| Back / Check again / pull to refresh | reload | Works; Back has no name |
| Connect / Install / Update / Open Health Connect | permission and store flows | Works; plain tap areas, 40–44 px |
| Access list (Exercise, Distance …) | read-only status | Works |
| Import N runs / per-run Import, Retry, Skip | import | Works; can stick (P1 #2) |
| Run card | opens the imported run | Works |
| Stop importing watch runs | turns import off at once | No explanation (P1 #4) |

## P1 — Bugs
1. **Declining the permission shows nothing** — after Connect the screen just says "Not connected" again; no "permission wasn't granted" with the way to allow it.
2. **One error can freeze the screen** — Connect and Import set "busy" and clear it only at the end (no `finally`), and reloading has no error handling; a thrown error leaves every button disabled or the spinner running.
3. **Buttons aren't real buttons** — Connect, Install, Import N runs, Try again and Open Health Connect are plain tap areas (not announced, 40 / 44 px high); Back has no name.
4. **"Stop importing watch runs" acts instantly** with no word on what it does (imported runs stay) and no Undo.

## P2 — UX gaps
5. **Times are always 24-hour** ("Checked at 14:05", "Tue 3 Dec · 14:05") and English day names.
6. **A spinner on first load**; long imports show only a spinner on the button.
7. The connected state (runs list) couldn't be run here without a phone with Health Connect, so its large-text layout is **not verified**.

Text size: the not-connected state is fine at 1.5x and 2x.

## Fix status
6 of 7 fixed 2026-12-09 (7, the connected runs list, still needs a phone with Health Connect). Not committed, not device-checked.
1. Declining shows "Permission wasn't granted…" with an Open action on Android, or the Settings path on iOS.
2. Connect, Import, Skip, Stop and the first load are guarded (try / finally): the busy state always clears and a failed first check shows "Couldn't check Health Connect." + Try again. The History tab card's import has the same guard.
3. Connect / Install / Update / Open / Try again are real 48 px buttons; Back has a name.
4. Stop importing says "Import is off. Runs already imported stay." with Undo (`HealthImportService.restore`, no new permission prompt).
5. Times use the phone's format (12 / 24 hour, language).
6. Loading placeholders instead of a spinner.
