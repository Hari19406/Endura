# UI/UX Audit — Edit Profile

Date: 2026-12-09 (checked against the ui-ux-pro-max pre-delivery checklist)
Files: `lib/screens/edit_athlete_profile_screen.dart`
Opened from: Athlete profile (own) and You tab.
Method: code walk-through, contrast ratios computed from the tokens, and a widget run at 1.5x / 2x text on a 375 px phone.

## Every control checked
| Element | Action | Status |
|---|---|---|
| Back | leave | Discards changes silently (P1 #5) |
| Save (app bar) | save, pop with the new profile | Works; spinner, error banner |
| Photo + camera badge | pick, crop, upload | Works; no label, can't remove (P2 #6) |
| Display name / Bio / City | text fields with limits | Works; name can be blank (P1 #4) |
| Use my location | fills city + country | Works; overflows at large text (P1 #2) |
| Country | searchable sheet | Works |
| Public profile switch | toggles privacy | Works; wrong description (P1 #1) |

## P1 — Bugs
1. **Wrong privacy promise** — "When off, only you can see your profile, stats and gear." A private profile still shows name, photo, bio and counts to everyone, and accepted followers see stats, gear and runs. Also not said: turning it on accepts pending follow requests.
2. **Overflows at large text** — the "Use my location" row overflows at 1.5x and 2x text.
3. **Errors can be out of sight** — the error banner is at the top of a scrolling form while Save is in the app bar; scrolled down, nothing seems to happen.
4. **Blank name can be saved** (it then shows as "Runner"), no inline message.
5. **Two save models, silent exit** — the photo uploads when picked, the rest only on Save; backing out throws the text edits away without asking (Edit Activity asks).

## P2 — UX gaps
6. **Screen readers** — field labels are separate text, so the fields have no name; the photo button has no label; no way to remove a photo.
7. **Low contrast** — the privacy note and hints use the faint grey (2.9:1 dark, 1.8:1 light; 4.5:1 needed).
8. **Limits are silent** — name (40) and bio (160) just stop accepting text; no counter.
9. **Keyboard** — no Next / Done, and it doesn't close on scroll.

## Fix status
All 9 fixed 2026-12-09. Not committed, not device-checked.
1. Privacy text now matches (everyone sees name/photo/bio; only approved followers see runs); "Going public accepts pending follow requests" note.
2. Location row wraps; no overflow at 1.5x / 2x text (tested).
3. Errors scroll into view and are announced.
4. Name required, inline error.
5. Discard prompt when leaving with changes; note "Your photo saves as soon as you choose it". Also fixed: emptying the bio / city / country and removing the photo now really save (`AthleteProfile.withFields`; `copyWith` used to keep the old value).
6. Field labels read with the field; photo button named; Remove photo added.
7. Hints and notes use readable greys. 8. Counter at 80% of a limit. 9. Next / Done keys, keyboard closes on scroll.
