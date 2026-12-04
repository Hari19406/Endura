# UI/UX Audit — Next Queue

Screens not yet audited (do these in the next audit round):

- Athlete Profile (`athlete_profile_screen.dart`)
- Find Runners / Athlete Discovery (`athlete_discovery_screen.dart`)
- Athlete list (followers / following)
- Manage Plan (`manage_plan_screen.dart`)
- Invite Friends (`invite_friends_screen.dart`)
- Best Efforts detail (`best_efforts_detail_screen.dart`)
- Milestones
- Edit Profile (`edit_athlete_profile_screen.dart`)
- Feedback & Support (`feedback_screen.dart`)
- Watch / Health import (`watch_import_screen.dart`)
- Full-screen route map, Run photo viewer
- Auth / sign-in (`auth_screen.dart`)

## Pending fixes (deferred)

- **Feed #5 — Block / mute a runner: NOT DONE.** Needs a `blocks` table (migration + RLS), a ⋯ menu entry on feed cards / activity detail / profile, and filtering of blocked athletes out of the feed, profiles, comments and discovery. Deferred 2026-11-24.
- **Run #8 — Auto-pause: NOT DONE.** User said not now (2026-11-28); changes how time/distance are tracked.

## Fix progress

- 01 Feed — fixed 2026-11-24 (7 of 8; block/mute pending above). Not committed, not device-checked; run-report migration not pushed.
- 05 Run summary — all 10 fixed 2026-11-28. Not committed, not device-checked.
- 02 Run screen — fixed 2026-11-28 (keep-screen-on done in Settings; auto-pause not doing for now). Also fixed Run summary P1 #1/#2. Not committed, not device-checked.
- 03 Home — all 10 fixed 2026-11-28 (°C/°F is its own Settings switch; loading 10 s / 8 s / 15 s). Not committed, not device-checked.
- 04 Activity detail — all 10 fixed 2026-11-28 (block/mute still deferred). Not committed, not device-checked.
- 06 You — all 8 handled 2026-11-28 (tab swipe kept off on purpose). Not committed, not device-checked.
- 07 Pre-run briefing — all 8 fixed 2026-11-28. Not committed, not device-checked.
- 08 Plan overview — all 7 handled 2026-11-28. Not committed, not device-checked.
- 09 Settings — all 10 handled 2026-11-28 (per-type push switches deferred: need backend). Not committed, not device-checked.
- 10 Notifications — all 7 handled 2026-11-28 (activity list + push routing; push not live yet). Not committed, not device-checked.
- 11 Paywall — all 8 handled 2026-11-28. Not committed, not device-checked.
- 12 Onboarding — 1, 2, 4, 5, 7 fixed (coming-soon rows kept per user; first half shows 21) + progress-ring loader 2026-11-28; #6 shorten flow deferred (user). Not committed, not device-checked.
- 13 Edit Activity — 1, 2, 5, 6 fixed 2026-11-28; #3 edit distance/time deferred; #4 delete already in Activity detail ⋯. Not committed, not device-checked.

Done: 01 Feed · 02 Run · 03 Home · 04 Activity detail · 05 Run summary · 06 You · 07 Pre-Run Briefing · 08 Plan Overview · 09 Settings · 10 Notifications · 11 Paywall · 12 Onboarding · 13 Edit Activity
