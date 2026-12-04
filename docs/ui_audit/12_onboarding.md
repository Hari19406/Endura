# UI/UX Audit — Onboarding

Date: 2026-11-24
Files: `lib/onboarding/onboarding_screen.dart` (flow, top/bottom bars), `onboarding_pages.dart` (pages), `plan_reveal_page.dart`, `other_race_times.dart`, `free_trial_page.dart` (flag off)
Flow: Goal → Race details → Experience → Race goal → Target time* → Weekly volume → Runs per week → Day picker → Long-run day → Current time → Plan start → Review (plan reveal) → Build plan → Welcome. (*skipped per funnel; General fitness / Run faster / Intro funnels skip race pages.)
Method: code walk-through of every page, control and state (no device run).

## Every control checked
| Element | Action | Status |
|---|---|---|
| Top bar ‹ back | previous page; on first page pops if pushed | Works; small target |
| Progress bar | advances, never rewinds on skips | OK |
| Continue (bottom) / "Back to plan" (edit mode) | next page / return to reveal | Works; disabled until valid |
| Goal options: Upcoming race, General fitness, Run faster, Intro to running | start funnel | Work |
| Goal options: Get back into running, Return from injury | — | Always "Coming soon" |
| Race details: distance chips, date, name | input | OK |
| Experience / Race goal / Run capability option rows | single select | Work (`GestureDetector`) |
| Target / current time wheels, "I don't know" text links | input / skip | Work |
| Weekly volume stepper (±) | input | Works |
| Runs per week slider + live preview, Day picker, Long-run day | input | Work |
| Plan start: today / next week | select | Works |
| Plan reveal: tune + edit rows | edit → jump to page → "Back to plan" | Works; tiny text |
| Build plan animation (steps) → Welcome | save plan | Works; offline saves local copy |
| Android system back | — | Not handled |

## P1 — Bugs / Accessibility

1. **System back is not handled**
   - Problem: no `PopScope` anywhere in onboarding. Android back (or iOS swipe when pushed from Home) closes the whole flow instead of going to the previous question — all answers lost; on first launch it can exit the app.
   - Fix: `PopScope` that calls `_prev()` and only leaves on the first page (with a "Discard your answers?" confirm after page 2).

2. **Option rows and back button aren't accessible buttons**
   - Problem: 18 `GestureDetector`s in `onboarding_pages.dart` (every answer row, chips) with zero Semantics — screen readers can't tell what's selected. Top-bar back is an 18px icon with 8px padding (~34px).
   - Fix: Semantics(button, selected) on rows; 48px back target with "Back" label.

## P2 — UX Gaps

3. **Dead "Coming soon" goals on the first screen** — "Get back into running" and "Return from injury" can never be picked; first impression of an unfinished app. Hide until built (or offer "Notify me").
4. **No exit / save-and-leave** — re-plan from Home has no ✕; only back-tapping through every page. Add a close button when the flow is pushed.
5. **Tiny text** — 13 sub-11px styles in pages, 8 in plan reveal (8 / 9 / 9.5 / 10px).
6. **Long before value** — up to 12 questions before the plan reveal; consider showing a partial plan preview earlier (runs-per-week page already does — extend that pattern), or merge Long-run day into Day picker.
7. **Fixed-dark theme** — onboarding ignores light mode by design (`EC.*`); fine, but the hand-off to a light-mode Home is a hard flash. Consider a fade transition on completion.

## Fix status (2026-11-28)

Handled 1–5 and 7; #6 (shorten the flow) deliberately left for later (user). Not committed, not device-checked.
1. `PopScope` on OnboardingScreen: system back → previous question (ignored on the build page); first page leaves via `_leave()`; "Discard your answers?" once 2+ pages answered. First-run root on page 1 can still exit the app.
2. `_A11yTap` (MergeSemantics + button/selected/label + 44px min) replaces the 17 answer/chip/stepper GestureDetectors; steppers say "Decrease/Increase", runs chips "N runs a week". Back = 48px IconButton, tooltip "Back".
3. Not done — user asked to keep the "Coming soon" rows. Also: the first-half goal row shows "21" (it had become a sparkle in the crown→sparkle swap).
4. ✕ (tooltip "Close") in the top bar only when the flow is pushed (re-plan), same discard check.
5. 21 sub-11px styles → 11px (13 pages + 8 plan reveal).
7. AppInitializer fades between stages (AnimatedSwitcher 450 ms, 0 with reduce-motion).
Extra (user request): build-plan loader redesigned — 168px progress ring with % counting up (equal share per step; the save step creeps toward 96% and only hits 100% when the save succeeds and stays on 100% (no ✓ — user)), live-region current-step line, checklist kept below; amber ring on failed sync; respects reduce-motion.
