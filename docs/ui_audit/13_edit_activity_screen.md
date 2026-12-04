# UI/UX Audit — Edit Activity Screen

Date: 2026-11-24
Files: `lib/screens/edit_activity_screen.dart`
Opened from: Activity detail pencil (own, local runs).
Method: code walk-through of every icon, field and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| ← Back (tooltip "Back") | leave; "Keep editing / Discard" dialog if unsaved | Works (`PopScope`) |
| Title field | edit, max length enforced | Works |
| Description field (2000) | edit | Works |
| Photos section | add / remove / reorder photos | Works; saves outside Save (see P2) |
| How it felt (gauge) | RPE sheet 1–10 + "Not rated" (✓ current) | Works |
| Private notes (lock, 2000) | edit | Works |
| Shoes (sneaker) | shoe sheet + "No shoes" | Works |
| Race switch | mark as race | Works |
| Visibility (globe / users / lock) | Everyone / Followers / Only me sheet | Works |
| Mute activity switch | hide from feeds; disabled for Only me with reason | Works |
| "Discard unsaved changes" | reset fields (only when dirty) | Works |
| Save Activity (gradient pill, Semantics) | save locally → cloud push → pop | Works; spinner, error snackbar |
| Run missing state | "This run isn't on this phone any more." | OK |

## P1 — Bugs

1. **Load can hang forever**
   - Problem: `_load()` calls `getRunById` outside any try/catch; if it throws, `_run` stays null and the screen shows a spinner indefinitely.
   - Fix: catch and show an error with Retry.

## P2 — UX Gaps

2. **Two save models on one screen** — photo changes apply immediately, while every other field waits for Save; "Discard unsaved changes" doesn't undo photo edits. Label the photos card ("Photos save instantly") or fold them into Save.
3. **Can't fix the run's data** — no way to edit distance, time, date/time, or workout type (e.g. correct a GPS glitch or a forgotten Stop). Common in running apps; at least allow trimming/correcting distance.
4. **No Delete here** — delete lives as a top-level icon on Activity detail (flagged there); moving it into this screen's bottom (danger zone) would be safer and more expected.
5. **Cloud sync failure is silent** — the push is fire-and-forget; fine for retry, but a small "Saved on this phone, syncing…" note would set expectations offline.
6. **Spinner on load** — 60px-padded bare spinner; a field skeleton would avoid layout jump.

## Fix status (2026-11-28)

1, 2, 5, 6 fixed; 3 deferred (own feature: editing distance/time/date needs splits, pace, best efforts, plan compliance and cloud recalculated); 4 skipped (Delete already moved into Activity detail's ⋯ menu). Not committed, not device-checked.
1. `_load` catches read errors → "Couldn't load this run." + Try again (48px).
2. Note under photos: "Photos save as soon as you add or remove them."
5. Save awaits the cloud push up to 4 s (`_syncWait`); on failure/timeout it still saves locally, pops, and shows "Saved on this phone. We'll sync it when you're back online."
6. Field-shaped skeleton instead of the bare spinner.
