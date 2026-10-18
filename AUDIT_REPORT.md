# Overnight build report — 2026-10-17

Branch `main`, HEAD `0fe23aa` (unchanged). **Nothing was committed, pushed, stashed or checked out.** All changes are uncommitted in the working tree, alongside the unrelated work that was already there (maps, share cards, run screens). No Supabase schema or data changes.

## 1. Summary

| # | Task | Status |
|---|------|--------|
| 1 | Re-plan resets a first-timer's earned fitness | **Done**: fixed, plus 3 more bugs of the same kind on the re-plan path; tests added |
| 2 | First-timer "race day" copy | **Done** for Home header, post-run coach copy and Manage Plan. A few strings left on purpose (listed in §3) |
| 3 | General Fitness onboarding funnel | **Done (narrowest-correct engine version)**: funnel, engine path, reveal, welcome, Home/Manage Plan; tests added |
| 4 | Verify | **Done**: 0 analyzer errors/new issues; full suite 1512 pass / 2 fail, both failures proven to exist before this work |
| 5 | Memory + report | **Done** |

---

## 2. Fix #1: re-plan reset a first-timer's earned VDOT

**Root cause.** In `_OnboardingScreenState._computeVdot` ([onboarding_screen.dart](lib/onboarding/onboarding_screen.dart)) the `_firstTimerCapabilityMode` branch came before the `widget.shortenedMode` branch. A re-plan prefills `is_first_time_runner = true` and the saved `run_capability`. So a first-timer whose engine memory had climbed to vDOT 36 (non-provisional) got the old 30–34 estimate again, marked provisional.

**Change.**
- New pure rule `keepsEarnedVdot({replanning, storedVdotProvisional, newTimeEntered})` in [replan_vdot.dart](lib/onboarding/replan_vdot.dart). `_computeVdot` now checks it **first**. On a re-plan, a non-provisional VDOT from engine memory wins until the athlete moves a time wheel *on this pass*.
- New flag `_newTimeEntered` is set only by a real wheel edit (`_paceEdited`). It is not set when a time is restored from the last onboarding. The old check used `_paceTouched`, which restored times also set. Because of that, a **racer** re-plan used to recompute VDOT from the stored onboarding time and throw away any adaptation earned since. That now keeps the earned VDOT too.
- A capability answer still seeds the VDOT when the stored VDOT is provisional (the athlete never produced real evidence). This is tested.
- **Fitness page honesty (chosen option):** for a first-timer with an earned VDOT, the prefill opens the time wheel instead of "How long can you run without stopping?". The time page shows a teal note: *"Max already has your current fitness from your training (vDOT 36). Only change this if you have raced since."* The welcome summary reads "vDOT 36 from your training". *Rejected alternative:* pre-filling the wheel with a VDOT-equivalent time. It is more code and it puts a time on screen that the athlete never ran.

**Same-class bugs fixed on the re-plan path.**
1. **Placeholder time restored as evidence.** `_saveAll` always saves the wheel's `pace_*` values, including the untouched placeholder. A first-timer's engine memory later becomes non-provisional from runs. The prefill then restored the placeholder (for example "30:00 5K") as if it were a real time. Prefill now restores a stored time only if pref `vdot_is_provisional != true`. That pref is written only by onboarding and profile hydration, and `null` keeps the legacy behaviour.
2. **Stale first-timer flag after picking a race.** A re-plan starts on the race picker. A former first-timer who picked a real race kept `_isFirstTimeRunner = true`. As a result the experience and race-goal pages were skipped, the capability page came back, and `is_first_time_runner = true` was saved for a real race. Selecting a race now clears `_isFirstTimeRunner` / `_firstTimerHasTime`, which matches what "Upcoming race" already does in the full flow.
3. **Stale race answers in prefs.** `_saveAll` wrote `race_goal`, `race_name`, `race_city`, `time_to_beat_seconds` and `target_finish_seconds` only when they were non-null, and never cleared them. Manage Plan still reads the two time keys for its plan fingerprint. They are now written **or removed**. `run_capability` is kept only if it actually seeded this plan's VDOT (`_capabilityDrivesVdot`).

**Tests added:** [test/onboarding/replan_earned_vdot_test.dart](test/onboarding/replan_earned_vdot_test.dart) (5 tests). They seed `engine_memory_v2` JSON through `SharedPreferences.setMockInitialValues`, like `stored_time_distance_switch_test.dart` does.
- Pure rule: kept vs not kept.
- Shortened mode + stored non-provisional vDOT 36 + stored `run_capability` 20_40 ⇒ `debugVdot == (36, provisional: false)`.
- Shortened mode + provisional memory ⇒ the capability answer (32, provisional) still applies.
- Shortened mode: adding a manual 10K race ⇒ the experience page is asked again and the VDOT stays 36.

---

## 3. Fix #4 (task 2): first-timer "race day" copy

The pure copy lives in [lib/utils/plan_goal_copy.dart](lib/utils/plan_goal_copy.dart). `PlanGoalKind { race, firstTimer, fitness }` comes from `planGoalKindFor(goalRace, is_first_time_runner, race_id present)`. A first-timer needs the flag **and** no `race_id`. `'fitness'` never gets a countdown. No new storage key and no schema column.

### Strings changed (racers unchanged)

| Where | Before (racer, unchanged) | First-timer, after | General fitness, after |
|---|---|---|---|
| Home header [home_screen.dart](lib/screens/home_screen.dart) `_headerSubtitle` | `N days to 5K` | `N days to your first 5K` | date only |
| ″ | `1 day to 5K` | `1 day to your first 5K` | date only |
| ″ | `Race day — 5K!` | `Today's the day: your first 5K!` | date only |
| Home goal label `_raceLabel` | `'fitness'` fell through to `5K` | n/a | `General fitness` (also used by the plan-complete card: "You finished your General fitness plan") |
| Post-run coach [coach_message_builder.dart](lib/services/coach_message_builder.dart), ≤7 days | `Race week. Today was about staying sharp…` | `Final week before your first 5K. Today was about staying sharp…` | no race layer |
| ″ | `Race day tomorrow. The fitness is built…` / `N days out. …` | `Your first 5K is tomorrow. …` / `N days to your first 5K. …` | no race layer |
| ″ ≤21 days | `N days to race day — you're in the window…` | `N days to your first 5K — …` | no race layer |
| ″ taper | `…you're arriving at race day ready, not empty.` | `…you're arriving at your first 5K ready, not empty.` | (no taper phase) |
| ″ peak | `…that's exactly why race day will go differently for you.` | `…why your first 5K will go differently for you.` | (no peak phase) |
| Manage Plan date card [manage_plan_screen.dart](lib/screens/manage_plan_screen.dart) | caption `Race day`, section `RACE DATE` | `Your first 5K`, `GOAL DATE` | `Plan ends`, `PLAN END DATE`; goal-race grid hidden |
| Manage Plan overview title | `'fitness'` → `5K` | unchanged | `General fitness` |

The flag is passed into the post-run copy from [run_screen_summary.dart](lib/screens/run_screen_summary.dart): prefs are read where the summary already reads `goal_race`, then passed through `_SummaryData`. That file already had unrelated uncommitted edits. My hunks are only the new `goalKind`/`goalLabel` fields, the prefs read, the import, and the `'fitness' → tenK` mapping.

**Behaviour change to review (racers too).** The Home countdown now counts **calendar days** (`calendarDaysUntil`). The old `race.difference(now).inDays` combined with `race.isAfter(now)` showed "Race day — 5K!" on the **evening before** a midnight race date, and only the date on the race day itself. The wording is identical; it now appears on the right day. The post-run coach still uses the caller's existing `inDays` value (0 = "tomorrow"), so I left that semantics alone.

### Left as-is (deliberately)
- [plan_adaptation_service.dart](lib/services/plan_adaptation_service.dart) explanations ("rebuilt to race day", "the race taper", "final two taper weeks"). The service has no goal context and threading it means touching the adaptation coordinator. First-timers do have a taper and a goal day, so the wording is roughly right for them. **It is wrong for General fitness** (see §7).
- [share_context_loader.dart](lib/services/share_context_loader.dart) / [max_share_lines.dart](lib/utils/max_share_lines.dart) ("Race day, done", "N days out", "TO 5K DAY"). These are untracked, in-progress share-card work that I was told to leave alone. A fitness plan's synthetic end date would be treated as race day there (§7).
- [paywall_screen.dart](lib/screens/paywall_screen.dart) "Best for staying on track to race day": marketing copy.
- Onboarding plan-start "Both options land you on race day" (short regime). A first-timer can't reach the short regime: their runway is the synthetic plan length, which is ≥ the recommended length.
- Pre-run briefing and notifications: grep found no race-day strings.

**Tests:** [test/utils/plan_goal_copy_test.dart](test/utils/plan_goal_copy_test.dart) (13 tests). Covers kind detection, racer vs first-timer at 0/1/N days, fitness/past dates return null, calendar days around midnight, the header builder, labels, and post-run copy for racer / first-timer / fitness.

---

## 4. General Fitness funnel

### Page sequence (full flow)
`goal` → ~~racePicker~~ → **experience** ("What's your running experience?") → ~~raceGoal~~ → ~~targetTime~~ → **weeklyVolume** (10K reference, min 0 km) → **runsPerWeek** → **dayPicker** → **longRunDay** → **currentTime** (time wheel, all 4 distances, title "Got a recent run time?", provisional if untouched) → **planStart** ("How long do you want to train?": 8 / 12 / 16 wk, all start today; 12 marked recommended) → **review** (reveal) → **buildPlan** → **welcome**.

The skipping is done in `_isSkipped` (fitness ⇒ racePicker, raceGoal, targetTime). State is `bool get _isFitness => _goal == 'fitness'`. `_selectGeneralFitness()` follows the `_selectFirstTimer` pattern. `OPageGoal.onSelectGeneralFitness` is optional: hosts that don't wire it still get the "Coming soon" row. The answers flow through `_buildAnswers` → `OnboardingAnswers(goal: 'fitness')` → `PlanProjection` → `_saveAll` (`goal_race = 'fitness'`, `goal_intent = 'steady'`, race prefs cleared, `race_date` = synthetic end date) → `RacePlanBuilder` → `PlanMaterializationCoordinator.buildAndPersist` (already mapped unknown keys to 10K).

Copy: the reveal Goal row reads **"General fitness"** and is read-only (no edit target). "Speed workouts" becomes "Steady sessions". The welcome shows "Build your aerobic fitness" and "Your fitness plan is locked in", with no PROJECTED FINISH, no ALSO WITHIN REACH and no race-date chip. "Run faster (general fitness)" and the three "Getting started" rows are still **Coming soon**. They are the next candidates.

### Engine changes (all gated on goal key `'fitness'`)
- [race_plan_builder.dart](lib/engines/planner/race_plan_builder.dart): taper weeks = 0. **Every week is `TrainingPhase.base`** (the usual 3:1 cutbacks still apply, so 8/12/16-week plans end on a cutback week). Peak long run uses the 10K table, the volume ramp/peak/long-run cap use the 10K envelope, and a <4-week minimal plan never gets a taper week. Documented in a class-doc block.
  - The quality limit comes from existing rules, not new code: `HardDayPlanner.qualityCountFor(base) = 1` (also on cutbacks), and `WeekResolver` makes base-phase Q1 **threshold** for every experience level. Net result: mostly easy running + one long run + at most one controlled threshold session a week, **even on 6 days**. That is tested through `PlanMaterializer` for beginner, intermediate and advanced.
- [vdot_adaptation_guard.dart](lib/engines/runtime/vdot_adaptation_guard.dart): `taperWeeks('fitness') = 0`, so the last week of a fitness plan doesn't freeze upward VDOT nudges.
- `'fitness' → RaceDistance.tenK` added where the fallback was 5K: [plan_reveal_data.dart](lib/onboarding/plan_reveal_data.dart) (`OnboardingAnswers.raceDistance`, + `isGeneralFitness`), [volume_guidance.dart](lib/onboarding/volume_guidance.dart), [plan_overview_screen.dart](lib/screens/plan_overview_screen.dart), [run_screen_summary.dart](lib/screens/run_screen_summary.dart). Coordinator and ArchetypeTable already mapped it to 10K.
- Plan labels: [plan_history_repository.dart](lib/services/plan_history_repository.dart) and [cloud_sync_service.dart](lib/services/cloud_sync_service.dart) → "General Fitness Plan" (were "5K Plan" / "Training Plan"). These are string values only, no schema change.
- Constants/policy: [general_fitness.dart](lib/onboarding/general_fitness.dart) (`kGeneralFitnessGoal`, `kGeneralFitnessPlanWeeks`, verdict copy).

### Decisions made on your behalf
| Decision | Chosen | Rejected alternative |
|---|---|---|
| Phase structure | All-base + cutbacks (narrowest correct, no changes to resolver signatures, every view of the plan consistent) | base→build with a "max 1 quality" cap passed through `WeekResolver.resolve` / `PlanMaterializer` / `PlanOverviewScreen` / `WeekProjectionService` / reveal. Any caller that missed the cap would show 2 quality on 5+ days in build |
| Beginner quality | 1 threshold session/week (the engine has no zero-quality or strides-only base week; base already gives beginners threshold only) | 0 quality for beginners: needs a resolver change |
| Current-fitness page | Time wheel, all distances, provisional when untouched, fitness copy ("No time? Leave it…") | Run-capability question: aimed at new runners, while General fitness spans every level |
| Plan length | 8/12/16 weeks, all starting today (same pattern as the first-marathon runway) | Today/next-Monday × 3 lengths = 6 cards on a small phone. Weeks are Monday-anchored anyway |
| Experience page | Reused, title "What's your running experience?" | — |
| Reveal header | "12-week plan" (no race name) | — |

### Known limitations
- A fitness plan **ends on a cutback week** for 8/12/16 (week % 4 == 0). That reads as a gentle finish, but it is not a "normal" week.
- **Re-plan of a fitness plan only offers races.** The shortened flow starts at the race picker, so there is no way to "do another fitness block" from Home → re-plan yet.
- Phase label shows "Base Phase" for the whole block.
- The plan-adaptation banner copy and share cards still assume a race (see §7).
- `profiles.goal` will now receive `'fitness'`. No CHECK constraint shows up in `supabase/migrations/`, but I could not inspect the remote DB. If one exists, `saveProfile` fails non-fatally (it is caught).

### Tests added
[test/onboarding/general_fitness_test.dart](test/onboarding/general_fitness_test.dart) (15 tests):
- Goal page: "General fitness" is selectable with no snackbar; "Run faster" still shows "coming soon"; the fitness row is the only checked row.
- Funnel walk: race picker / race goal / target time are never shown; the wizard reaches the reveal; no "race day" / "projected finish" text on any page passed; VDOT provisional; 8/12/16 options; Continue does nothing until a length is picked.
- Builder at 8/12/16 weeks: requested length, no taper, no peak, long run every week, peak ≤ 10K envelope `peakKm.max` (65), long run ≤ 16 km, still ramps.
- Materialised plan on 6 days × 3 experience levels: ≤1 quality/week, always threshold, exactly one long run.
- 10K mapping; racer 10K still has its 2 taper weeks; VDOT guard taper = 0.
- Reveal: no taper and maxQuality ≤ 1 on 6 days; Goal row "General fitness" with no edit target; receipt has no race / finish / PR / projected wording.
- Welcome: no projected finish or projections.

---

## 5. Tests

Commands (run from the repo root):

| Command | Result |
|---|---|
| `flutter analyze <20 touched lib+test files>` | **0 errors, 0 warnings**, 34 infos. All 34 are pre-existing (`withOpacity`, `__`, curly braces). A script mapped every info to `git diff -U0`: only two land on changed lines, and both are re-indented lines from the **earlier** first-timer welcome work, not mine |
| `flutter analyze` (whole project) | 0 errors. 9 warnings, all in files I didn't touch (workout_resolver, settings_screen, you_screen, first_run_service, 3 tests) |
| `flutter test test/onboarding` | **156 passed, 1 failed** |
| `flutter test` (full, run twice: before and after the formatting pass) | **1512 passed, 2 failed** |

**Pre-existing failures (not caused by this work):**
1. `test/onboarding/runs_per_week_page_test.dart` "hero shows the recommendation…": `Found 0 widgets with text "RECOMMENDED"`. You flagged it as already failing. The test uses goal `'10k'`; my only change in that area adds a `'fitness'` arm. **Proof:** it fails the same way with `lib/onboarding/volume_guidance.dart` temporarily swapped for its HEAD version (my file restored afterwards, SHA-1 verified identical).
2. `test/screens/manage_plan_screen_test.dart` "confirming Remove Plan tears down…": `You must initialize the supabase instance before calling Supabase.instance` from `ProfileService.clearPlanFields` (manage_plan_screen.dart `_confirmDeletePlan`, untouched). **Proof:** it fails the same way with `lib/screens/manage_plan_screen.dart` swapped for its HEAD version (mine restored, SHA-1 verified). The test predates the cloud-first `clearPlanFields` guard and needs a ProfileService/Supabase stub.

Plan simulator golden (`test/engines/plan_simulator_audit_test.dart`) **passed**. Racer plan output is unchanged, so nothing was regenerated.

New tests: `replan_earned_vdot_test.dart` (5), `plan_goal_copy_test.dart` (13), `general_fitness_test.dart` (15). **No existing test was edited, weakened or deleted.**

Formatting: `dart format` was run on `coach_message_builder.dart` (format-clean before my edit) and the 3 new test files. It was **not** run on `home_screen.dart`, `race_plan_builder.dart` or `plan_history_repository.dart`, which were already not format-clean at HEAD; I hand-formatted my hunks there instead, so there are **no formatter-only hunks** anywhere. Line endings were checked byte-wise: CRLF files stayed CRLF, LF files stayed LF.

---

## 6. Manual checks for the morning (hot reload; Dev Launcher `lib/main_dev.dart` has the full and shortened onboarding)

1. **First-timer re-plan (Fix #1).** On a device where a first-5K plan exists and engine memory is non-provisional (or set `engine_memory_v2.vdotIsProvisional=false`, `vdotScore=36`, plus `run_capability=20_40`), open Home → re-plan (`OnboardingScreen(shortenedMode: true)`). Pick or add a race. Check that the experience and race-goal pages appear, and that the time page shows the teal "Max already has your current fitness… (vDOT 36)" note. Check that the receipt "Current fitness" reads `vDOT 36` and not a 30:00 placeholder. Then move a wheel and confirm the VDOT follows the new time.
2. **First-timer Home header.** After a first-5K onboarding (no race), Home's subtitle should read "Saturday, Oct 17 • 84 days to your first 5K". With `race_date` set to tomorrow it should read "1 day to your first 5K", and with today "Today's the day: your first 5K!". A racer with a listed race should still read "N days to 5K", and "Race day — 5K!" should now appear **on** race day, not the evening before. Also check Manage Plan's date card caption ("Your first 5K", section "GOAL DATE").
3. **General fitness end to end on a small phone (≈360×640).** Goal → General fitness (row highlights) → experience title fits → weekly volume (0 km tier visible) → runs/days/long run → "Got a recent run time?" (sub copy fits, no overflow) → plan length cards (verdict line under each "Start today"; 12 wk in teal) → reveal (header "12-week plan", Goal row has no "Edit" chevron, "Steady sessions 1 per week", typical week shows exactly one amber Tempo pill) → build → welcome ("Build your aerobic fitness", chips without a race date). Then on Home: header shows the date only. Manage Plan shows "General fitness", no GOAL RACE grid, "PLAN END DATE / Plan ends". Plan overview phases all "Base" with every 4th week reduced.
4. **Racer flow unchanged.** Upcoming race → pick a 10K → full funnel → reveal → welcome still shows PROJECTED FINISH / ALSO WITHIN REACH. Plan overview still ends with 2 taper weeks. Post-run summary inside 21 days still says "N days to race day".
5. "Run faster (general fitness)" and the three Getting-started rows still show the "coming soon" snackbar.

---

## 7. Not done / needs a decision

1. **Plan-adaptation banner copy for fitness plans.** The missed-week explanations in `plan_adaptation_service.dart` mention "race day" and "your final two taper weeks". A fitness plan has neither. This needs the goal threaded through `PlanAdaptationCoordinator.detect` → service, or fitness-neutral wording. Not done (service-level copy, product wording call).
2. **Share cards for fitness plans.** `share_context_loader.dart` treats `racePlan.raceDate` as race day, so a fitness plan's last day would get "Race day, done", "N days out" and "TO FITNESS DAY". It's untracked in-progress share work, so I left it. Suggested fix: return `plan: null` (or skip race situations) when `goalRace == 'fitness'`.
3. **Re-plan for a fitness user** only offers races (shortened flow starts at the race picker). Product decision: should re-plan show the goal page, or have a "start another block" path?
4. **Beginner quality on fitness plans.** Today it is 1 threshold session a week. If you want 0 (or strides only) for beginners, that needs a `WeekResolver`/`HardDayPlanner` change.
5. **Fitness plans end on a cutback week** (lengths are multiples of 4). If you'd rather end on a normal week, options are 7/11/15 or 9/13/17 lengths, or skipping the cutback in the last week.
6. **`is_first_time_runner` isn't in the cloud profile.** After a reinstall + cloud restore, a first-timer gets the racer countdown copy. Fixing it needs a profile column, i.e. a schema change, so I did not do it.
7. `profiles.goal = 'fitness'`: confirm there's no remote CHECK constraint (I can't inspect the remote DB).
8. Next goal-page candidates: **Run faster (general fitness)** (would need a quality=2 non-race variant), **Get back into running**, **Intro to running** (needs walk/run templates and a VDOT below the 30 floor), **Return from injury**.

---

## 8. Git state

`git status --short` (the long `?? .agents/skills/*` and `?? .claude/skills/*` lists are omitted; they were already there):

```
 M CLAUDE.md                                        (pre-existing)
 M lib/config/map_config.dart                       (pre-existing)
 M lib/engines/planner/race_plan_builder.dart       (mine)
 M lib/engines/runtime/vdot_adaptation_guard.dart   (mine)
 M lib/onboarding/onboarding_pages.dart             (pre-existing + mine)
 M lib/onboarding/onboarding_screen.dart            (pre-existing + mine)
 M lib/onboarding/plan_reveal_data.dart             (pre-existing + mine)
 M lib/onboarding/plan_reveal_page.dart             (pre-existing + mine)
 M lib/onboarding/volume_guidance.dart              (mine)
 M lib/screens/activity_detail_screen.dart          (pre-existing)
 M lib/screens/home_screen.dart                     (mine)
 M lib/screens/manage_plan_screen.dart              (mine)
 M lib/screens/plan_overview_screen.dart            (mine)
 M lib/screens/run_detail_screen.dart               (pre-existing)
 M lib/screens/run_screen.dart                      (pre-existing)
 M lib/screens/run_screen_summary.dart              (pre-existing + mine)
 M lib/services/analytics_service.dart              (pre-existing)
 M lib/services/cloud_sync_service.dart             (mine, 1 line)
 M lib/services/coach_message_builder.dart          (mine)
 M lib/services/location_service.dart               (pre-existing)
 M lib/services/plan_history_repository.dart        (mine, 1 line)
 M lib/utils/map_tile_support.dart                  (pre-existing)
 M lib/widgets/route_trace_painter.dart             (pre-existing)
 M lib/widgets/run_share_card.dart                  (pre-existing)
 M skills-lock.json                                 (pre-existing)
 M test/onboarding/best_time_wheels_test.dart       (pre-existing)
 M test/onboarding/marathon_plan_start_test.dart    (pre-existing)
 M test/widgets/run_share_card_test.dart            (pre-existing)
?? .claude/agents/  ?? .mcp.json  ?? docs/prototypes/overlay_batch_a/  ?? docs/prototypes/overlay_batch_b/   (pre-existing)
?? lib/onboarding/general_fitness.dart              (mine)
?? lib/onboarding/replan_vdot.dart                  (mine)
?? lib/onboarding/run_capability.dart               (pre-existing)
?? lib/services/share_context_loader.dart           (pre-existing)
?? lib/utils/max_share_lines.dart                   (pre-existing)
?? lib/utils/plan_goal_copy.dart                    (mine)
?? lib/widgets/map_attribution.dart  ?? lib/widgets/route_map_preview.dart  ?? lib/widgets/share_card_painters.dart   (pre-existing)
?? test/onboarding/first_timer_fitness_test.dart    (pre-existing)
?? test/onboarding/general_fitness_test.dart        (mine)
?? test/onboarding/replan_earned_vdot_test.dart     (mine)
?? test/utils/max_share_lines_test.dart  ?? test/widgets/route_map_preview_test.dart   (pre-existing)
?? test/utils/plan_goal_copy_test.dart              (mine)
?? AUDIT_REPORT.md                                  (this report)
```

Confirmed: `git log -1` = `0fe23aa` (unchanged); no commit, amend, push, stash, reset, checkout or branch switch was run. Two files were temporarily overwritten with their HEAD content to prove pre-existing failures, then restored byte-for-byte (SHA-1 checked): `lib/screens/manage_plan_screen.dart` and `lib/onboarding/volume_guidance.dart`.

---

## Real API Integration & Short-Plan Validation Audit

*Added 2026-10-17, after both agent passes (this report and `FUNNEL_AUDIT_REPORT.md`). Part A is audit only. Part B is implemented and tested. Nothing committed; no schema or remote changes.*

### A. Live data in the onboarding and plan-generation funnels

**Plan generation itself makes no network calls.** `RacePlanBuilder`, `PlanMaterializer`, `WalkRunProgram`, `RunFasterTargets` and `PlanProjection` are pure and local. **Weather and elevation are not used anywhere in onboarding or plan generation.** Weather is only read later (pre-run briefing), and there is no race-course elevation data (`RaceListing` has no terrain or elevation field; the reveal leaves terrain out on purpose). No endpoint is missing for those.

Every remote touchpoint in the funnels:

| # | When | Call | Remote | Timeout | On failure |
|---|---|---|---|---|---|
| 1 | Race picker opens | `RaceService.upcomingRaces(country: 'India', limit: 250)` ([race_service.dart](lib/services/race_service.dart)) | Supabase table `races` (synced daily from AIMS) | **None** | Error is swallowed and returns `[]`; the picker silently shows only the hard-coded presets |
| 2 | Onboarding opens | `UserNameService.refresh()` | `profiles` (display_name, first_name) | None | Falls back to auth metadata, then "Runner". OK |
| 3 | Build screen → `_saveAll` | `TrainingDaysService.save` → `EngineStateSyncService.syncTrainingDays` | `auth.updateUser` (user metadata) | **None** | Caught and logged; local copy kept |
| 4 | ″ | `EngineMemoryService.save` → `syncEngineMemory` (called **twice**: memory save, then `saveRacePlan`) | `auth.updateUser`, **full engine memory incl. the race-plan skeleton** | **None** | Caught and logged |
| 5 | ″ | `ProfileService.saveProfile` | `profiles` upsert | **None** | Returns `false`, which nobody checks; no user feedback |
| 6 | ″ (re-plan only) | `PlanHistoryRepository.snapshotPlan` | plan history | n/a (unawaited) | Fire-and-forget |
| 7 | Build screen → `_persistMaterializedPlan` | `PlanMaterializationCoordinator.buildAndPersist` → `PlanStore.saveAndSync` | `materialized_plans` (`upsert` + supersede delete) | **20 s** | `savedLocalOnly` → retry UI. **The only remote call with a timeout and user-visible handling** |
| 8 | Re-plan prefill | `EngineMemoryService.load`, prefs | local only | n/a | No remote profile history is fetched during onboarding |

**Findings, by severity**

1. **Hard-coded preset races use guessed dates (high: the plan targets the wrong day).** `RaceService.popularRaces` holds 16 world races with a fixed month/day rolled to the next year (`next(4, 21)` for Boston, `next(4, 27)` for London, and so on). Real dates move every year; Boston, for example, is the third Monday in April. Presets are merged into the live list **even when online** (deduped only by exact name) and look the same as real listings. Picking one builds the whole plan, taper included, toward a date that can be days off. Fix options: drop presets when the live fetch succeeds; label them "date approximate, confirm before you start"; or move them into the `races` table with real dates.
2. **The build screen can hang offline (high: a stuck last onboarding step).** `_saveAll` awaits four remote writes in sequence (#3, #4×2, #5) with **no timeout**. Errors are caught, but a socket that hangs (captive portal, very weak signal) blocks the screen before the 20 s-guarded materialisation even starts. Fix: wrap each sync in `.timeout(...)` (or run the cloud syncs unawaited after the local writes, the same pattern as #6).
3. **Engine memory, including the full race-plan skeleton, is stored in Supabase auth user metadata (medium: scaling risk).** `syncEngineMemory` writes `memory.toJson()` into `auth.users.user_metadata`. That metadata is embedded in every JWT, so the session token grows with plan length (a 20-week skeleton is many KB). Large JWTs can exceed header or cookie limits and slow every request. Also, each `updateUser` call rewrites the whole metadata blob, so writes #3 and #4 can race each other. Recommended API contract: move engine memory to its own table (`engine_state(user_id pk, payload jsonb, updated_at)`). That is a schema change, so it needs a migration and a decision; not done.
4. **The race fetch is silent and has no timeout or retry (medium).** On error or offline, the athlete sees presets with no "couldn't load races" message and no retry, and nothing tells them the list is incomplete. A Supabase request with no timeout also leaves the loading spinner up indefinitely. Fix: `.timeout(10s)`, an inline "Showing popular races only. Retry" row, and analytics.
5. **Profile save failure is invisible (medium).** `saveProfile` returning `false` is ignored. The plan still exists locally and in `PlanStore`, but `profiles.goal`, `race_date` and so on stay stale for the social and Home hydration paths. This is the same open question as the `profiles.goal` CHECK constraint (§7.7): the new keys `'fitness'`, `'run_faster'` and `'intro'` would fail here silently if a constraint exists. The remote DB can't be checked from here.
6. **`is_first_time_runner` and `run_capability` exist only in local prefs (low).** After a reinstall + cloud restore they're lost (already noted in §7.6). They need profile columns, which is a schema change.
7. **Plan-start cards can show the wrong week count for a very close race (low, found while doing B).** `_planStartOptions` clamps each card with `max(4, weeks)`, so a race 2 weeks away (via "Continue anyway" on the short-notice sheet) shows "4 wk". The plan builder uses the real date, so only the card label is wrong. The new warning card states the real week count. Not fixed (copy and label only; flagged).

**Data models that need an API contract**

| Model | Remote | Contract notes |
|---|---|---|
| `RaceListing` ([race_listing.dart](lib/models/race_listing.dart)) | `races` (read) | `race_date` must be the real event date; `distance_label` is free text parsed client-side by `_distKey` (fragile: "21.1K" works, "Half" works, "HM" doesn't). Suggest a normalised `distance_key` column |
| `UserProfile` | `profiles` (upsert) | `goal` now takes `5k / 10k / half_marathon / marathon / fitness / run_faster / intro`; confirm no CHECK constraint, or widen it by migration |
| `EngineMemory` | `auth.user_metadata` | Should move to its own table (finding 3) |
| `MaterializedPlan` | `materialized_plans` (`user_id, plan_id, inputs_fingerprint, built_from_vdot, schema_version, payload`) | Already versioned (`schema_version`), with an outcome enum and retry. The model to copy for the others |
| Training days | `auth.user_metadata` | Same issue as finding 3, but small |

### B. Short-plan warnings (implemented)

**Where:** the plan-start page (`OPage.planStart`), which is the last choice before the reveal and plan build, in every funnel that has it. Warnings are amber cards with a **title, the reason the window is short, and a recommended minimum**. They inform and never block, the same "interception, never a wall" approach as the short-notice sheet. The existing short-notice sheet at race pick (runway below the distance minimum) is unchanged and still fires first.

**Thresholds** (all in [plan_length_warning.dart](lib/onboarding/plan_length_warning.dart)):

| Warning | Fires when | Recommended minimum |
|---|---|---|
| Short race build | `PlanRunway.regime == short`, i.e. weeks below the recommended runway: 5K 8, 10K 10, half 12, marathon 16. Extra sentence when below the hard minimum (5K 4, 10K 5, half 6, marathon 8) | The distance's recommended weeks |
| Short open block | Selected length below the goal's recommended length: General fitness 8 < 12, Run faster 8 < 12, Intro 6 < 10. Shown only once that option is selected | The goal's recommended weeks |
| Ambitious target (racers with "PR" or "target time") | `required = vDOT(target) − current vDOT` > `max(2.0, 2 × typical gain)`, where typical gain = {beginner 3, intermediate 2, advanced 1} vDOT per 12 weeks × plan weeks / 12. Skipped when current fitness is a placeholder (provisional), there is no target, or the target is slower than current fitness | `ceil(required × 12 / (2 × gain per 12))` weeks, capped at 20. Above 20 it says "more than one training block" and suggests a realistic target time instead |

The gain table is now shared (`kVdotGainPer12Weeks`) with the welcome page's finish projection, so the warning and the projection can't disagree.

**Exact UI copy** (`{…}` = filled in):

- **Short build for a {5K / 10K / half marathon / marathon}**
  "Mileage has to rise gradually, and you still need easier weeks to taper before race day. With {weeks} weeks, Max shortens every phase: a quicker ramp and less time at peak volume." *+ if below the minimum:* " Under {minimum} weeks there is not enough time to build new fitness, so the plan mainly sharpens what you already have." *then:* "Recommended: {recommended}+ weeks for a {distance}. Your plan is {weeks} weeks, so it will be compressed."
- **Short walk/run plan** (Intro, 6 wk): "{weeks} weeks is not enough to build safely to 30 minutes of running from walk/run. This plan stops at 8-minute runs with short walks. Moving up faster raises the risk of shin and knee niggles for new runners." / "Recommended: at least 10 weeks."
- **Short speed block** (Run faster, 8 wk): "{weeks} weeks leaves 2 base weeks and about {n} full speed weeks once the easier cutback weeks are taken out. Speed work takes a few weeks to absorb, so expect smaller gains." / "Recommended: at least 12 weeks." ({n} = 4 for 8 weeks: weeks 3, 5, 6, 7.)
- **Short fitness block** (General fitness, 8 wk): "Aerobic fitness builds slowly, and much of the gain comes after the first 6 to 8 weeks of steady running. {weeks} weeks is a good start, but expect a smaller change." / "Recommended: at least 12 weeks."
- **Ambitious target for {weeks} weeks**: "Your current fitness points to about {current time} for a {distance}. {target} needs roughly {x.x} more vDOT, and a {weeks}-week plan usually adds about {y.y}. Chasing the gap means training paces that are faster than your body is ready for." / "Recommended: allow at least {n} weeks, or aim for about {realistic time} on this plan." *or, beyond 20 weeks:* "That is more than one training block away. Aim for about {realistic time} on this plan, then build on it."

**Not covered (by design or out of scope):** first-timers (fixed 12 weeks, or 16/18/20 for a marathon, never short); Run faster "pace jump" (Run faster has no target time, only a current baseline, so there is no jump to check); Manage Plan's restart/rebuild paths (they don't go through the plan-start page). No analytics event for warnings shown yet.

**Files changed (this pass)**

- **New:** [lib/onboarding/plan_length_warning.dart](lib/onboarding/plan_length_warning.dart), [test/onboarding/plan_length_warning_test.dart](test/onboarding/plan_length_warning_test.dart) (15 tests).
- [lib/onboarding/onboarding_pages.dart](lib/onboarding/onboarding_pages.dart): `OPagePlanStart` gets `extraWarnings` and a `warnings` getter, and renders `_PlanWarningCard` (title + body) in place of the single amber line. `_RaceProjection` uses the shared gain table. **Layout fix:** the option card's text column is now `Expanded`, because the test caught a horizontal overflow (long verdicts such as "Recommended: ends with 30 minutes of running" pushed the weeks chip off a narrow screen).
- [lib/onboarding/onboarding_screen.dart](lib/onboarding/onboarding_screen.dart): `_targetGapWarning` getter, passed to the plan-start page.
- `PlanRunway.warningFor` is unchanged (its existing tests still pass); the new race card embeds it.

**Tests:** `flutter test test/onboarding/plan_length_warning_test.dart`: 15/15 pass. Coverage: race short/matched/surplus, below the minimum, every short open-goal option for all three goals, the run-faster week count, the target gap (reachable, ambitious, longer plan fixes it, recommended weeks clear it, provisional/no-target/slower), and widget rendering (Intro 6 vs 10 vs nothing selected; racer runway + extra warning). Full `flutter test`: **1568 passed, 2 failed**. The 2 are the known pre-existing failures (§5). `flutter analyze` (whole project): **0 errors**, 160 issues (was 162; my card uses `withValues` in place of the two `withOpacity` calls). `dart format` was run only on files that were format-clean apart from my hunks; CRLF line endings were preserved.

**Manual checks:**
1. Racer, marathon picked 9–12 weeks out: on the plan-start page, the "Short build for a marathon" card shows below the two start cards on a 360-px phone, with no overflow.
2. Racer, half, race goal "Beat my PR" with a time-to-beat about 15 min faster than the current-time entry: the "Ambitious target…" card appears on the plan-start page. With a close time, no card.
3. Intro: tap "6 wk" and the card appears; tap "10 wk" and it disappears. Same for "8 wk" on Run faster and General fitness.
4. The option cards on all three open goals: the verdict text now wraps instead of overflowing on a small phone.
