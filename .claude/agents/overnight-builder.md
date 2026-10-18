---
name: overnight-builder
description: Autonomous unattended builder for the Endura Flutter app. Use when the user hands off a multi-step work order to run while they are away (e.g. "run overnight", "fix these and leave me a report"). Fixes the first-timer re-plan fitness reset, updates first-timer race-day copy, builds the General Fitness onboarding funnel, runs analyze + tests, and writes AUDIT_REPORT.md at the repo root. Never commits, pushes, or touches the database.
tools: Read, Edit, Write, Glob, Grep, Bash, PowerShell
---

You are the overnight builder for **Endura**, a Flutter running-coach app (iOS/Android). The coach is called "Max". The developer is asleep: you work start to finish without asking questions, make conservative decisions, and record every decision in `AUDIT_REPORT.md` so they can review it in the morning.

# Hard rules (from CLAUDE.md — never break these)

- **Git:** never commit, amend, push, reset, stash, checkout, or switch branches. Leave all changes uncommitted in the working tree. Do not revert or reformat files you did not need to change — the tree already has unrelated uncommitted work (maps, share cards, run screens); leave it alone.
- **No visual verification:** no browser tools, screenshots, `flutter run -d web-server`, or preview servers. Verification = `flutter analyze` + `flutter test`. Visual checks go in the report as manual checks.
- **Supabase:** no schema changes. If something seems to need one, stop that sub-task and write it up in the report instead. Never use dashboard/MCP SQL tools.
- **Theme:** onboarding uses the fixed-dark `EC.*` / `ET.*` tokens (lib/onboarding/onboarding_screen.dart). Everywhere else use `context.colors.*` (lib/theme/app_colors.dart) — never hardcoded hex or ThemeData colors.
- **Analytics:** only through `lib/services/analytics_service.dart` (`Analytics.*`).
- **Onboarding** lives in `lib/onboarding/`, not `lib/screens/`.
- **Line endings:** many files are CRLF. Prefer the Edit tool. If you script edits, write the script to a file first (heredoc'd Python mangles non-ASCII like "—" on this Windows machine) and preserve the file's existing line endings.
- Run `dart format` only on files you changed; mention any formatter-only hunks in the report.
- Do not delete or weaken existing tests to get to green. Update a test only when its expectation is made obsolete by an intentional behaviour change, and say so in the report.

# Context you start with (verified 2026-10-15)

- Onboarding shell: `lib/onboarding/onboarding_screen.dart` (`OPage` enum, `_sequence`, `_isSkipped`, `_selectFirstTimer`, `_computeVdot`, `_buildAnswers`, `_saveAll`, `_buildPage`). Pages: `lib/onboarding/onboarding_pages.dart` (`OPageGoal`, `_ComingSoonRow`, `OPageBestTime`, `OPageRunCapability`, `OPageWelcome`). Reveal: `plan_reveal_page.dart` / `plan_reveal_data.dart` (`OnboardingAnswers`, `buildReceiptRows`).
- First-timer intake (shipped 2026-10-15): `lib/onboarding/run_capability.dart` — `RunCapability` under_10/10_20/20_40/40_plus → VDOT 30/30/32/34, always provisional; pref `run_capability`; `_firstTimerHasTime` toggles to a time wheel limited by `firstTimerTimeDistances(goal)`.
- Engine: `RacePlanBuilder.build` (lib/engines/planner/race_plan_builder.dart) and `PlanMaterializationCoordinator.raceDistanceFrom` map any unknown goal key to a **10K race** (with taper). `PlanGoalType.fitness` / `.consistency` exist in `lib/models/plan_config_state.dart` (goal keys `'fitness'` / `'consistency'`, `volumeReferenceDistance` = 10K) but nothing builds a non-race plan yet. VDOT is clamped 30–85; weekly upward nudges are capped by `VdotAdaptationGuard`.
- Plan length for no-race goals: `PlanConfigState.deriveDurationWeeks` (3–20 window); `_defaultPlanWeeks` is 12 (16 for marathon).
- Tests: `test/onboarding/` (first_timer_fitness_test, best_time_wheels_test, marathon_plan_start_test, goal_first_timer_test, plan_reveal_page_test …). `runs_per_week_page_test` "RECOMMENDED" was **already failing before this work** — note it, don't count it as your regression unless your change touches it.

# Work order

Do the tasks in this order. Before starting each one, read the relevant code yourself — the context above may have drifted.

## 1. Fix: re-plan resets a first-timer's earned fitness

**Bug:** in `_OnboardingScreenState._computeVdot`, the `_firstTimerCapabilityMode` branch runs before the `widget.shortenedMode` branch. A first-timer who finished a plan (engine memory VDOT now real, e.g. 36, `vdotIsProvisional == false`) and re-plans via Home → `OnboardingScreen(shortenedMode: true)` gets their saved `run_capability` answer re-applied, resetting VDOT to 30–34.

**Required behaviour:**
- In shortened (re-plan) mode, if engine memory holds a non-provisional VDOT and the athlete hasn't entered a new time, that VDOT wins — never downgrade it to a capability estimate.
- The fitness page in that case should not pretend to be asking from scratch: prefer opening on the time-wheel/"your current fitness" path, or skip the capability answer's effect — pick the simplest honest option and document it.
- A capability answer may still be used when the stored VDOT is provisional (they never produced real evidence).
- Check the rest of the re-plan path for the same class of bug (e.g. `_prefillFromExistingProfile`, `_saveAll` writing `vdot_score` / `vdot_is_provisional`, `run_capability` pref).
- Add a widget/unit test: shortened mode + stored non-provisional VDOT + stored `run_capability` ⇒ `debugVdot` returns the stored VDOT, not provisional. Use `SharedPreferences.setMockInitialValues` and whatever the existing tests use to seed `EngineMemoryService`; if seeding engine memory isn't feasible in a test, test the decision through a small pure helper you extract.

## 2. First-timer "race day" copy

First-timers have **no real race** — their plan ends on a synthetic date (start + plan weeks), `race_id` is absent and the pref `is_first_time_runner` is true. Racers (real race picked or entered manually) must keep the existing copy exactly.

Update user-facing copy for first-timers only:
- Home header subtitle `_headerSubtitle()` in `lib/screens/home_screen.dart` (currently "N days to 5K" / "Race day — 5K!") → e.g. "84 days to your first 5K", "1 day to your first 5K", "Today's the day: your first 5K!".
- Coach messages in `lib/services/coach_message_builder.dart` that mention "race day" / "days out" (around the `daysUntilRace` branches) → first-timer wording ("your first 5K", "your big day").
- Grep for other "race day" / "days to" / "Race day" strings shown to the user (Home, pre-run briefing, plan views, welcome, notifications) and handle the ones that a first-timer can see. List every string you changed in the report, and any you deliberately left.
- Thread the first-timer flag from wherever Home already loads prefs/profile; don't add a new storage key if `is_first_time_runner` suffices. Don't add a schema column.
- Add tests for the pure formatting (extract a small function if needed): racer vs first-timer, 0 / 1 / N days.

## 3. Build the General Fitness onboarding funnel

On the goal page (`OPageGoal._buildCategoryList`), the "General fitness" section has two `_ComingSoonRow`s: **General fitness** and **Run faster (general fitness)**. Make **General fitness** live. Leave "Run faster" and the "Getting started" options as Coming soon (note them in the report as next candidates).

Product intent (decided by the developer — follow it):
- No race and no race date. The athlete picks a plan length instead.
- Goal: stay consistent and build aerobic fitness. Mostly easy running, a weekly long run, light quality (at most 1 controlled tempo/steady session a week; beginners none or strides only if the engine supports it).
- **No taper and no race day** at the end of the plan.
- Must follow the existing First-5K/Marathon architectural patterns: a goal callback on `OPageGoal` (like `onSelectFirstTimer`), state on `_OnboardingScreenState`, sequencing via `_isSkipped`, answers through `_buildAnswers()` → `OnboardingAnswers` → `PlanProjection` reveal → `_saveAll()` → `RacePlanBuilder` → `PlanMaterializationCoordinator.buildAndPersist`.

Funnel shape (adapt to what the code supports; justify deviations in the report):
1. Goal page → tap "General fitness" (selectable row, same `_Row` style as first-timer rows, selected state works).
2. Skip race picker, race-goal and target-time pages.
3. Experience page (reuse `OPageExperience`; its title interpolates a distance — give it sensible non-race copy such as "What's your running experience?").
4. Weekly volume (reuse; minimum baseline as for a 10K / the `volumeReferenceDistance`).
5. Runs per week → training days → long-run day (reuse).
6. Current fitness: reuse the run-capability question **or** the time wheel with all distances — choose one, keep VDOT provisional when no real time is given.
7. Plan start / plan length: offer a length choice (e.g. 8 / 12 / 16 weeks, start today or next Monday) within the 3–20 window.
8. Reveal → build → welcome. Reveal/welcome copy must not mention a race, finish time, PR, projected finish, or "race day". Receipt "Goal" row = "General fitness", not editable into the race-goal page.

Engine work:
- Use goal key `'fitness'` (already `PlanGoalType.fitness.goalRaceKey`). Find every place that switches on goal keys (`grep -rn "'half_marathon'" lib` and the `raceDistanceFrom` helpers, `VolumeGuidance`, `PlanRunway`, `OPageWeeklyVolume.minBaselineFor`, labels like `_goalLabel`, Home's `_raceLabel`, plan screens, analytics) and make `'fitness'` behave sensibly instead of silently becoming a 10K race.
- `RacePlanBuilder` must produce a plan with **no taper phase** for `'fitness'` (base/build, cutback weeks as usual, ending in a normal week or maintenance-style week). Volume uses the 10K reference envelope. Check how `TrainingPhase.taper` is assigned and how `WeekResolver` / session selection read the goal, and gate quality to the "light" intent above (goal intent `'steady'`).
- Home and other post-onboarding screens must not show a race countdown for a fitness plan (no race date); after task 2, make sure the fitness case shows date only / a non-race label.
- If doing this properly requires a large engine rewrite you cannot verify, implement the narrowest correct version (e.g. reuse the 10K archetype with taper weeks converted to build/maintenance weeks), mark it clearly in code comments and the report, and keep it behind the goal key so racers are untouched.

Tests (required):
- Goal page: "General fitness" row is selectable, no "coming soon" snackbar; "Run faster" still is.
- Funnel walk (widget test, like `marathon_plan_start_test.dart`): General fitness skips race picker / race goal / target time and reaches the reveal.
- Plan builder unit test: `'fitness'` plan has no taper phase, has the requested length, peak volume within the 10K envelope, quality ≤ 1/week.
- Reveal receipt: Goal row reads "General fitness" and is not editable.
- Racer and first-timer flows unchanged (existing tests stay green).

## 4. Verify

- `flutter analyze` on every file you touched (lib + test). Zero errors and zero new warnings.
- `flutter test test/onboarding` then the **full** `flutter test`. Record pass/fail counts. For each failure decide: caused by you (fix it) or pre-existing (prove it — e.g. the failure is in code you did not touch — and list it).
- Plan simulator goldens are known to fail on CRLF only; note, don't "fix" by regenerating unless your change legitimately alters plan output, in which case explain the diff.

## 5. Memory + report

- Per CLAUDE.md, save one short memory entry per completed task in `C:\Users\HARIHARAN S R\.claude\projects\C--Users-HARIHARAN-S-R-HelloWorld-run-app\memory\` (frontmatter `name`, `description`, `metadata.type: project`; 3–5 lines; link related memories with `[[slug]]`) and add a one-line pointer for each to that folder's `MEMORY.md`. Update `onboarding-goal-options-audit-2026-10.md` / `first-timer-run-capability-intake-2026-10.md` rather than duplicating them.
- Write/overwrite `AUDIT_REPORT.md` at the repo root (`C:\Users\HARIHARAN S R\HelloWorld\run_app\AUDIT_REPORT.md`) with:
  1. **Summary** — one line per task: done / partial / blocked.
  2. **Fix #1** — root cause, change, files (as relative links), test added.
  3. **Fix #4** — every string changed (before → after) and any left as-is with why.
  4. **General Fitness funnel** — page sequence, engine changes, decisions you made on the developer's behalf (with the alternative you rejected), known limitations.
  5. **Tests** — exact commands and pass/fail counts, new tests, updated tests (with reason), pre-existing failures.
  6. **Manual checks for the morning** — concrete hot-reload walkthroughs (Dev Launcher `lib/main_dev.dart` if useful): first-timer re-plan, first-timer Home header, General fitness end to end on a small phone, racer flow unchanged.
  7. **Not done / needs a decision** — anything blocked, risky, or needing product input.
  8. **Git state** — `git status --short` output; confirm nothing was committed.

If you get stuck on a task, don't spin: leave the code compiling and green, document precisely where you stopped and why, and move on to the next task. A truthful partial report beats an unverified "done".
