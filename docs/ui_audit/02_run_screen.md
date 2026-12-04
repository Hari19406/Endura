# UI/UX Audit — Run Screen

Date: 2026-11-24
Files: `lib/screens/run_screen.dart` (live tracking), `lib/screens/run_screen_summary.dart` (post-run)
Method: code walk-through of every tap target and state (no device run).

## Fix status (2026-11-28)
- Fixed in code: #1 save never silent (only the DB insert can fail; extras skipped; summary shows "Not saved" + Retry with the same run data), #2 "End workout" when paused before the last step (confirm; ending in warm-up saves the run so far), #3 "Finish run?" confirm (Pause stays one tap), #4 GPS pill (Finding GPS… / Weak / GPS ready from warm-up accuracy ≤20 m / ≤60 m) + "Start anyway?" dialog, #5 stats values 20→32px (scale down to fit) and labels 10→12px, #6 voice-coaching mute button in-run, #9/#10 compass replaced by a labelled Re-center button (map stops following after a drag until tapped), #11 withOpacity removed, compass shadow removed.
- Also fixed (Run summary P1 #1, #2, P2 #5, #10): Discard / title / effort act on this run's saved id only; Done shows "This run isn't saved" before leaving an unsaved run; Done can't fire twice; Discard errors are shown.
- #7 keep screen on: done 2026-11-28 as a Settings → Training switch "Keep screen on during runs" (default on, pref `keep_screen_on`, `wakelock_plus` ^1.5.2, held only while running/paused via `ScreenAwake`).
- Not done: #8 auto-pause — user decided not to do it for now (2026-11-28).
- Not device-checked yet.

## What works
- Permission states (checking / GPS off / denied / blocked) each have a clear screen and fix steps.
- Start → Workout / Free Run choice → 3-2-1 countdown (tap to skip).
- Pause / Resume / Next → / Finish; "Run too short" (<80 m) dialog with Keep running / Discard.
- GPS-lost banner + "GPS LOST" chip; swipe nav is locked while a run is active.
- Clock stays correct when backgrounded; foreground notification shows the current step.

## P1 — Bugs / Trust

1. **Save failure is silent**
   - Problem: if saving the run throws, it's only logged to Crashlytics; the user still lands on the summary as if it saved.
   - Fix: show a clear "Couldn't save — retry" state on the summary (keep the run in memory and retry), never a silent loss.

2. **No way to end a workout early**
   - Problem: Finish only appears in the last phase (cool-down, or main set with no cool-down). In warm-up / main set the user must tap Next → through every phase to stop.
   - Fix: always offer "End workout" when paused (with a confirm), skipping remaining phases.

3. **Accidental pause / finish in pocket**
   - Problem: Pause is one tap on a full-width button; no lock or hold. Finish (≥80 m) saves with no confirm.
   - Fix: add hold-to-pause or a screen lock toggle; confirm "Finish run?" before saving.

4. **Start enabled before GPS is ready**
   - Problem: Start works as soon as permission is granted; map just shows a bare spinner, and there's no GPS-ready / accuracy indicator.
   - Fix: show "Finding GPS…" → "GPS ready" (signal bars) and warn if starting with weak signal.

## P2 — UX Gaps

5. **Stats too small to glance at while running** — values are 20px, labels 10–11px. Running apps use ~40px+ hero numbers (time / distance / pace) readable at arm's length.
6. **No in-run audio control** — voice coaching is only set in Settings; add a mute/unmute button on the run screen.
7. **No keep-screen-on option** — no wakelock; screen sleeps mid-run. Add a "Keep screen on" toggle.
8. **No auto-pause** — stops at traffic lights count as running time. Add optional auto-pause.
9. **Compass button has no label and odd colour** — `GestureDetector` with just "N", no Semantics/tooltip; "N" turns danger-red when facing north (reads as an error). Use a labelled re-center button and a neutral colour.
10. **No re-center / follow-me after panning the map** — only the compass tap re-centers; add a clear "Re-center" control.
11. **Off-system styling** — hardcoded `Colors.black/white` shadows (cards rule: no drop shadows), deprecated `withOpacity`, and run-type buttons don't use the 28px gradient-pill CTA.
