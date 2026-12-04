# UI/UX Audit — Pre-Run Briefing Screen

Date: 2026-11-24
Files: `lib/screens/pre_run_briefing_screen.dart`, `lib/screens/pre_run_check.dart` (readiness sheet — currently off via `enableReadinessPaceAdjustment`)
Opened from: Home "View Workout", Home / Plan Overview day taps.
Method: code walk-through of every icon, tap target and state (no device run).

## Every icon / option checked
| Element | Action | Status |
|---|---|---|
| ← Back | pop | OK |
| Title + "date · N km total" | info | OK |
| Status chip (✓ Completed / ⏭ Skipped) | info | OK |
| Weather card (icon, temp, feels-like · place, impact bar, ›) | none | › arrow does nothing |
| "Enable Weather Adjusted Pacing" switch | ease paces | Works; disabled under 0.5% |
| Step cards (warm-up / intervals / cool-down) | info | OK |
| Start Workout / Start Run / Run Anyway | → Run screen | Works; only after scrolling |
| Run Again (completed) | → Run screen | Works |
| View Activity (completed + linked) | → Activity detail | Works; silent if run not found |
| Link Activity | sheet of unlinked runs → mark day done | Works; has empty state |
| Skip Workout | confirm → mark skipped → pop | Works; no undo |

## P1 — Bugs / Trust

1. **Misleading failure messages**
   - Problem: Link failure always says "this day is already completed" and Skip failure says "already completed or skipped", whatever actually went wrong (offline, storage error). View Activity silently does nothing if the run isn't found.
   - Fix: generic "Couldn't link — try again" unless the real reason is known; message when the linked run is missing.

2. **Weather card shows a › arrow but isn't tappable**
   - Problem: false affordance — users tap and nothing happens.
   - Fix: remove the chevron, or open a weather/pacing explainer.

## P2 — UX Gaps

3. **Start button only reachable after scrolling** — CTAs sit after all step cards plus a 48px gap (deliberate). For long interval sessions Start is far off-screen; consider a pinned bottom CTA once the user has scrolled the steps once, or a compact "Start" in the header.
4. **Skip has no undo** — after Skip the screen pops; add an Undo snackbar (Run Anyway exists but you have to reopen the day).
5. **Jargon in weather copy** — "Tier 2: Low Impact"; drop "Tier N", say "Heat may slow you ~10 s/km".
6. **Temperature unit missing / fixed** — "Feels like 31°" with no C/F; follow the unit preference.
7. **Switch has no accessible label** — the Semantics of the toggle isn't tied to "Weather adjusted pacing".
8. **Hardcoded `Colors.white`** on the primary button and step-card badges instead of `c.onAccent`.

## Fix status (2026-11-28)

All 8 fixed. Not committed, not device-checked.
1. Link/Skip failures re-read the day (`PlanStore.dayAt`) and say "already completed" / "already skipped" only when true; otherwise "Couldn't link this run. Try again." / "Couldn't skip this workout. Try again." View Activity on a missing run → "This run isn't on this phone any more."
2. Weather card › removed (it wasn't tappable).
3. Pinned Start bar (`briefing-pinned-start`) slides in once you've scrolled and the in-page Start is still off screen; in-page CTA order unchanged.
4. Skip → pop → "Workout skipped." + Undo (5 s) → `PlanStore.clearDaySkipped` (+ `MaterializedDay.copyWith(clearSkippedAt:)`), refreshes the plan.
5. "Tier N: …" → "Heat and humidity may slow you about 10s/km" / "No pace change needed today".
6. Temp + Feels like use the °C/°F setting (`TemperatureUnit.format`).
7. Weather switch row wrapped in MergeSemantics.
8. Start button + step-card header text → `c.onAccent`; gauge marker → `c.textPrimary`. Start blue `_kStartBlue` kept (matches warm-up/cool-down cards).
