# UI/UX Audit — Manage Plan

Date: 2026-12-09 (ui-ux-pro-max checklist + 1.5x / 2x text run on a 375 px phone)
Files: `lib/screens/manage_plan_screen.dart`
Opened from: Plan overview ("Manage").

## Every control checked
| Element | Action | Status |
|---|---|---|
| Back | leave | Discards edits silently (P1 #2); no name |
| Goal race grid | pick distance | Works; not announced as selected |
| Race date card | date picker | Can crash for a near date (P1 #3) |
| Race time rows / + Add time | sheet | Works |
| Tip / gap cards (Use, Dismiss, Yes / tough day) | answer | Works; 36 px buttons |
| Long-run day | pick a training day | Works; ~41 px wide, state not announced |
| Save Changes | save, maybe "Update paces?" sheet | Works; always enabled |
| Remove Plan | confirm sheet, then remove | Works; no progress (P2 #7) |

## P1 — Bugs
1. **Load can hang** — the plan load has no error handling; a failed read leaves the spinner forever, no Retry.
2. **Edits are lost silently** — change the goal, date, race times or long-run day, press back, and everything is dropped without a prompt (Edit Profile / Edit Activity ask).
3. **Date picker can crash** — its earliest date is 14 days away, but a race inside 14 days is the picker's starting date, which breaks it.
4. **Weekly volume ignores miles** — "WEEKLY VOLUME" always says km, even in miles mode.
5. **Overflows at 2x text** — the "YOUR RACE TIMES / Sets your paces" header and the race-date card's "N weeks left" pill overflow (fine at 1.5x).

## P2 — UX gaps
6. **Screen readers** — goal tiles, day buttons, race rows, the tip buttons, the date card and Save are plain tap areas: not announced as buttons, no selected / disabled state; the back arrow has no name.
7. **Small targets** — tip / gap buttons ~36 px high, day cells ~41 px wide (48 needed).
8. **Remove Plan gives no progress** — after you confirm, nothing shows while it works (several seconds offline), and it can be tapped twice.
9. **Save looks the same whether or not anything changed**, and sits at the bottom of a long page.
10. **Disabled long-run days** rely on a faint colour only.

## Fix status
All 10 fixed 2026-12-09. Not committed, not device-checked.
1. Load errors show "Couldn't load your plan." + Try again.
2. Back asks "Discard changes?" when the goal, date, race times or long-run day changed.
3. The date picker starts at the earliest allowed date for a near race.
4. Weekly volume follows km / mi.
5. Race-times header and the "weeks left" pill wrap at 2x text (tested); goal tiles grow with the text size.
6-7. Goal tiles, race date, race-time rows, tip / gap buttons, long-run days and Save are real buttons (ripple, announced, selected state), 48 px high; day cells are ~44 px wide (7 across 375 px). Back has a name.
8. Remove Plan shows a spinner and blocks double taps and leaving.
9. Save Changes appears in a pinned bar only when something changed.
10. Non-training days are struck through and announced "… not a training day".
Also found by the tests: a centred button in the pinned bar stretched to cover the whole screen; the bar now has a fixed height.
