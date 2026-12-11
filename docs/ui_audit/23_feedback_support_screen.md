# UI/UX Audit — Feedback & Support

Date: 2026-12-09 (ui-ux-pro-max checklist + 1.5x / 2x text run)
Files: `lib/screens/feedback_screen.dart`
Opened from: Settings → Support, and the You tab.

## Every control checked
| Element | Action | Status |
|---|---|---|
| Report a Bug | opens a form in the browser | Works; no hint it leaves the app |
| Request a Feature | opens a form in the browser | Works |
| Contact Support | opens the email app | Works; dead end without one (P1 #2) |
| Back | leave | Works |

## P1 — Bugs
1. **Overflows on small phones and large text** — the page isn't scrollable: on a 375 x 560 phone the content overflows by 86 px at 1.5x text and 467 px at 2x.
2. **No email app = nothing useful** — it only says "Email support.endura@gmail.com", with no way to copy it; a link that fails to open can also throw instead of showing the message.

## P2 — UX gaps
3. **Browser links look like in-app rows** (a caret) — show that they open the browser.
4. **The support email has no app version or phone info**, which support needs; pre-fill version and OS in the body (the person can edit it).
5. **"HOW CAN WE HELP?" isn't a heading** for screen readers.

## Fix status
All 5 fixed 2026-12-09. Not committed, not device-checked.
1. The page scrolls (no overflow on a 375 x 560 phone at 2x text).
2. A failed email or link open is caught; with no email app a snackbar offers "Copy" for the address.
3. The two forms show an "open in browser" icon and are announced as links; a note says so.
4. Support emails carry the app version and OS (`supportEmailUri`; spaces encoded properly, they used to become "+"); the note tells people they can delete it.
5. "HOW CAN WE HELP?" is a heading.
