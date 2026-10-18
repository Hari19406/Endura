# Funnel build report: Run faster + Intro to running (2026-10-17)

Branch `main`, HEAD `0fe23aa` (unchanged). **Nothing was committed, pushed, stashed or checked out.** No Supabase schema or data changes, no browser or screenshot checks. `AUDIT_REPORT.md` was not modified.

## 0. Prerequisite check

`AUDIT_REPORT.md` exists. Its §1 table shows General Fitness (#3), fix #1 (re-plan VDOT) and fix #4 (first-timer copy) all **Done**. That work is uncommitted but complete and tested, so this pass went ahead.

## 1. Summary

| # | Task | Status |
|---|------|--------|
| 1 | "Intro to running" (Getting started) funnel | **Done.** Walk/run program, sub-30 pacing only inside the Intro scope, funnel, reveal, welcome, step timeline/HUD copy |
| 2 | "Run faster" funnel | **Done.** Time is required (Continue stays disabled until a wheel moves), Q1 tempo + Q2 intervals paced from that time |
| 3 | Verify | **Done.** 0 analyzer errors, 0 issues on any changed line. Full suite **1553 pass / 2 fail**; both failures are the known pre-existing ones. Plan-simulator golden passes without regeneration |
| 4 | Report + memory | **Done** |

Out of scope, left as "Coming soon" on purpose: **Get back into running** and **Return from injury** (no injury flow and no medical screening, per the guardrails).

---

## 2. Intro to running (goal key `intro`)

### Funnel
`goal` → **dayPicker** (3 days pre-selected) → **planStart** (6 / 10 / 12 weeks, 10 recommended) → **review** → buildPlan → welcome.

`_isSkipped` skips racePicker, raceGoal and targetTime (the same as every open goal). It also skips experience, weeklyVolume, runsPerWeek, longRunDay and currentTime. `_selectIntro()` sets experience `just_starting`, baseline 0 km, 3 runs a week and clears all race fields. Saved values: `goal_race = 'intro'`, `goal_intent = 'steady'`, `is_first_time_runner = false`.

### Walk/run archetype ([walk_run_program.dart](lib/engines/plan/walk_run_program.dart), new)
- There are 10 stages. They start at 8 × (1 min jog / 1:30 walk) and end with 25 then 30 minutes of continuous running. Stage to stage, the longest run segment never gets shorter and the walk-to-run ratio never grows.
- `stageIndexFor(week, total)` never moves up more than one stage a week. A 10-week plan is one stage a week. A 12-week plan spreads the stages out (some repeat). Both end at 30 minutes continuous. A 6-week plan ends at 3 × 8 min.
- Each session has 3 blocks: a 5-min brisk-walk warm-up, the main block, and a 5-min walk cool-down.
- **The main block is one `ResolvedBlock`:** `durationSeconds` = jog, `reps` = cycles, `recoverySeconds` = walk, `isRpeOnly: true`, label `'Run / walk'`, template id `'walk_run'`. Hill repeats already use this shape, so the logger, JSON persistence, duration-based compliance matching (`estimatedDuration`) and adaptation scaling all work unchanged. **No new `WorkoutIntent`** (intent is `aerobicBase`), so none of the many exhaustive switches change. **No template was added to `WorkoutLibrary`**, so the race resolver can never pick a walk/run.
- `distanceKm` per rep is the estimated ground covered per jog + walk cycle. Recovery distance is not counted anywhere in the engine, but the walking is real distance on the GPS track. The weekly `targetKm` equals the sum of the sessions.
- `kIntroMaxRunsPerWeek = 4`: a schedule with more days (e.g. edited later in Settings) gets an even spread of 4 sessions, and the other days are rest.

### VDOT floor: isolated to Intro
- The global floor is **unchanged**: `vdotFromPr`, `pacesFor`, `PlanMaterializer` (`builtFromVdot`), `EngineRuntime` and `EngineMemory` all still clamp to 30–85. Tests prove a 45-min 5K still gives 30 and `pacesFor(20) == pacesFor(30)`.
- `IntroPacing` is the only place a pace is resolved below 30. At 30 and above it uses the Daniels E band exactly. Below 30 it scales the VDOT-30 band by the ratio of Daniels velocities at about 62% of VO2max, so the curve is continuous at 30. Intro floor `minVdot = 20` (any lower and the jog would be slower than a brisk walk); beginner `startVdot = 25` (jog ≈ 9:40 /km).
- Engine memory stores **30, provisional** for an Intro athlete. `IntroPacing.effectiveVdot(30) = 25`, which means "nothing earned yet". Anything above 30 counts as earned and is used as-is.

### Engine wiring (all gated on `'intro'`)
- [race_plan_builder.dart](lib/engines/planner/race_plan_builder.dart) `_buildIntroPlan`: every week is base, quality 0, no long run, taper 0. `targetKm` = walk/run estimate × sessions.
- [plan_materializer.dart](lib/engines/plan/plan_materializer.dart): new `walkRun:` flag (default false) → `_materializeWalkRun`. It keeps the same frozen-week carry-over and sets `isCutback: false`. [plan_materialization_coordinator.dart](lib/engines/plan/plan_materialization_coordinator.dart) passes `walkRun: isIntroGoal(goalRace)`, so onboarding, the Home self-heal and Manage Plan rebuilds all produce walk/run plans.
- [plan_reveal_data.dart](lib/onboarding/plan_reveal_data.dart) `PlanProjection._buildIntro` and the [plan_overview_screen.dart](lib/screens/plan_overview_screen.dart) fallback both use the same `WalkRunProgram.resolveWeek`, so every view shows the same week.
- [workout_step_timeline.dart](lib/widgets/workout_step_timeline.dart) / [workout_step_hud.dart](lib/widgets/workout_step_hud.dart): label-gated copy ("WARM-UP WALK", "RUN / WALK", "8 × 1 min", "1:30 walk", effort cues, no pace window). Workouts without these labels render exactly as before.
- [run_screen_summary.dart](lib/screens/run_screen_summary.dart): the ad-hoc "next session" projection (race-style weeks) is skipped for Intro, so the generic line shows instead.

### Reveal / welcome
The tune controls (FINE-TUNE card) are hidden. The receipt shows: Goal "Run 30 minutes" (read-only), Sessions "3 walk/runs a week", Available days (editable), Weekly distance, Plan length (editable) and Current fitness "Starting from walk/run". The welcome card reads "Start running", "Your walk/run plan is locked in." and "3 walk/runs a week", with no projections.

## 3. Run faster (goal key `run_faster`)

### Funnel
`goal` → experience ("running experience?") → weekly volume → runs/week → days → long-run day → **currentTime (mandatory)** → planStart (8 / 12 / 16 weeks, 12 recommended) → review → build → welcome.

**Mandatory time.** `_canContinue` for `currentTime` returns false while `_isRunFaster && !_paceTouched`. This uses the existing wheel interaction state: `_paceTouched` is set only by a real wheel edit (`_paceEdited`, which the wheel desync fix already guards against programmatic syncs). It is reset when the distance changes, because a time only means something at the distance it was run. The page title is "Your current best time", with copy saying the time is required, an amber hint ("Scroll the wheels to your time to continue."), and no "I don't have a time" link. The VDOT comes from the entered time and is non-provisional.

### Engine (all gated on `'run_faster'`)
- Weeks 1–2 are base (one tempo). From week 3 every week is build, with 3:1 cutbacks, **no peak and no taper**. Volume, ramp, peak and long-run cap use the 10K envelope (same as General fitness).
- **Q2 on 4-day weeks.** `HardDayPlanner.qualityCountFor(build)` gives 2 only on 5+ days. A new nullable **`WeekTarget.qualityCountOverride`** ([race_plan.dart](lib/models/race_plan.dart)) is set to 2 only on non-cutback Run-faster build weeks. [week_resolver.dart](lib/engines/plan/week_resolver.dart) uses it unless the week is a cutback or has fewer than 4 days. The field is null for every other plan and is **written to JSON only when set**, so race, fitness and Intro skeletons serialise byte-identically. That is why the golden passes. Because the override lives on the skeleton, the reveal, materialiser, overview and projection service all see it with no resolver signature changes.
- Intents come from the existing layer: 10K build gives Q1 = threshold (tempo / cruise intervals at T pace) and Q2 = VO2max (I pace). **Beginners keep the engine-wide safety rule:** Q2 stays threshold, with no VO2 or speed work (tested).
- **Pace scaling.** [run_faster_targets.dart](lib/engines/plan/run_faster_targets.dart) (new) `RunFasterTargets.forVdot(vdot)` gives the tempo (`PaceZone.tempo`) and interval (`PaceZone.vo2Intervals`) bands. The reveal shows them as "Session paces: Tempo 4:35–4:45 /km · Intervals 4:05–4:10 /km", which is editable and jumps to the time page. Tests check that the materialised Q1/Q2 main blocks match these bands, and that they get faster with a faster baseline.

## 4. Shared changes

- [open_goals.dart](lib/onboarding/open_goals.dart) (new): an `OpenGoal` spec (block lengths, verdicts, plan-start subtitle, welcome head, "locked in" line) for fitness, run_faster and intro. The General-fitness strings are the exact strings that shipped. `OPagePlanStart`, `OPageExperience` and `OPageWelcome` read from it. `OPageWelcome` takes an optional `openGoal`; `isGeneralFitness: true` still works on its own.
- [onboarding_pages.dart](lib/onboarding/onboarding_pages.dart) `OPageGoal`: new optional `onSelectRunFaster` / `onSelectIntro`. When a host leaves them null, the original "Coming soon" rows render unchanged, so the existing `general_fitness_test` "Run faster is still coming soon" test still passes as written.
- [plan_goal_copy.dart](lib/utils/plan_goal_copy.dart): `isOpenEndedGoal` maps the new keys to `PlanGoalKind.fitness` (no countdown on Home, "Plan ends" in Manage Plan, no race layer in coach copy). Labels are "Run faster" and "Intro to running".
- Key mappings to the 10K reference: `VolumeGuidance`, `OnboardingAnswers.raceDistance`, `PlanOverviewScreen`, run summary. `PlanGoalType.fromGoalRaceKey('intro')` maps to `consistency`. `VdotAdaptationGuard.taperWeeks` = 0 for both keys. Plan labels: "Run Faster Plan" / "Intro to Running Plan" (strings only).

## 5. Files changed (this pass only)

**New:** `lib/engines/plan/walk_run_program.dart`, `lib/engines/plan/run_faster_targets.dart`, `lib/onboarding/open_goals.dart`, `test/engines/walk_run_program_test.dart` (20 tests), `test/engines/run_faster_plan_test.dart` (13), `test/onboarding/run_faster_intro_funnel_test.dart` (7).

**Edited (my hunks only; files that already had uncommitted work kept every other hunk):** `lib/models/race_plan.dart`, `lib/engines/plan/week_resolver.dart`, `lib/engines/plan/plan_materializer.dart`, `lib/engines/plan/plan_materialization_coordinator.dart`, `lib/engines/planner/race_plan_builder.dart`*, `lib/engines/runtime/vdot_adaptation_guard.dart`*, `lib/models/plan_config_state.dart`, `lib/utils/plan_goal_copy.dart`*, `lib/onboarding/onboarding_screen.dart`*, `lib/onboarding/onboarding_pages.dart`*, `lib/onboarding/plan_reveal_data.dart`*, `lib/onboarding/plan_reveal_page.dart`*, `lib/onboarding/volume_guidance.dart`*, `lib/screens/plan_overview_screen.dart`*, `lib/screens/run_screen_summary.dart`*, `lib/services/cloud_sync_service.dart`*, `lib/services/plan_history_repository.dart`*, `lib/widgets/workout_step_timeline.dart`, `lib/widgets/workout_step_hud.dart`. (* = already had uncommitted edits before this pass.)

Before starting, the whole working tree (`git diff` plus copies of `lib/` and `test/`) was snapshotted to the session scratchpad. `dart format` was run only on files that were format-clean in that snapshot, so there are **no formatter-only hunks** in anyone else's code. Files that were not format-clean (week_resolver, plan_materializer, race_plan_builder, plan_config_state, plan_history_repository, timeline, HUD) were hand-formatted, and I checked that none of my added lines is over 80 columns. CRLF/LF line endings were checked for every edited file and are unchanged.

## 6. Test output

| Command | Result |
|---|---|
| `flutter analyze` (whole project) | **0 errors.** 9 warnings, all pre-existing in untouched files (workout_resolver, settings_screen, you_screen, first_run_service, 4 test files). 162 issues total; a script mapped every issue against my changed/added lines and the new files and found **0** |
| `flutter test test/engines/walk_run_program_test.dart test/engines/run_faster_plan_test.dart` | 33/33 pass |
| `flutter test test/onboarding/run_faster_intro_funnel_test.dart` | 7/7 pass |
| `flutter test` (full) | **1553 passed, 2 failed** (previous run: 1512 / 2) |

The two failures are the known pre-existing ones (proved against HEAD in `AUDIT_REPORT.md` §5). Neither test file was edited:
1. `test/onboarding/runs_per_week_page_test.dart` "hero shows the recommendation and the picker selects a day": `Expected: exactly one matching candidate / Actual: _TextWidgetFinder:<Found 0 widgets with text "RECOMMENDED": []>`
2. `test/screens/manage_plan_screen_test.dart` "confirming Remove Plan tears down…": `You must initialize the supabase instance before calling Supabase.instance` (from `ProfileService.clearPlanFields`).

`test/engines/plan_simulator_audit_test.dart` "compliant plan output matches the golden" **passed**. The golden was not regenerated (`git status test/engines/goldens` is clean). **No existing test was edited, weakened or deleted.**

What the new tests cover: stage monotonicity; at most one stage a week at every length from 1 to 20; the 6/10/12 end stages; block shape and duration (28:30 for stage 1); JSON round trip; display helpers; Intro pacing continuity, monotonicity, clamp and "faster than a walk"; the global floor unchanged; the Intro skeleton and materialised plan; the ≤4-session cap; frozen-week carry-over; the coordinator persist/reload path; 5K plans never get a walk/run; timeline labels. For Run faster: pace scaling from 27/23/19-min 5Ks; tempo slower than intervals and matching the pace table; base→build with no peak or taper; the override only on full build weeks; override JSON round trip; racers never carry the key; 4-day Q1 threshold + Q2 VO2 with cutbacks at 1; materialised Q1/Q2 paces equal the baseline bands; the beginner safety rule; the 3-day fallback; a 10K racer on 4 days is untouched. Funnels: the Continue gate (disabled, then enabled after a wheel drag, disabled again on a distance switch, enabled when switching back); Intro skips every unasked page; Intro VDOT is (30, provisional); Intro receipt rows.

## 7. Decisions made on your behalf

| Decision | Chosen | Rejected alternative |
|---|---|---|
| Walk/run representation | One main block (`durationSeconds` + `reps` + `recoverySeconds`), labelled. Fits every existing consumer | Explicit alternating run/walk blocks: 16+ timeline rows and HUD steps, and walking would need a recovery-type redesign. A new `WorkoutIntent.walkRun`: touches dozens of exhaustive switches |
| Where walk/run is generated | `WalkRunProgram`, called from the materialiser behind a coordinator flag | Adding templates to `WorkoutLibrary`: the race resolver could pick them and template-count tests would shift |
| Sub-30 VDOT | `IntroPacing` only (floor 20, start 25); engine memory stays 30 provisional | Storing 25 in engine memory: every global clamp would silently raise it back to 30, and it would change the floor semantics |
| Intro sessions/week | Fixed 3 (runs-per-week page skipped), capped at 4 if days are edited later | Letting beginners pick 5–7 walk/runs: no rest days |
| Intro plan lengths | 6 / 10 / 12 weeks, 10 recommended (one stage a week to 30 min) | The old row copy said "5-week", which is too steep from zero; the copy was updated |
| Intro cutbacks | None (`isCutback: false`); 12-week plans repeat stages instead | 3:1 cutbacks on a time-based progression |
| Run faster Q2 on 4 days | `WeekTarget.qualityCountOverride` (nullable, JSON-only-when-set) | Passing a cap through `WeekResolver.resolve` and every caller (rejected in the previous run for the same reason); requiring 5+ days |
| Run faster beginners | Keep the engine rule: Q2 = threshold (cruise intervals), no VO2 | Forcing VO2 for anyone who chose Run faster |
| Run faster phases | 2 base weeks, then build to the end, 3:1 cutbacks | Peak phase: its Q2 is race-specific work with no race pace to aim at |
| Run faster time gate | `_paceTouched` per distance (already set only by real wheel edits) | `_newTimeEntered`: it is not reset when the distance changes, so a 5K edit would unlock a 10K placeholder |
| Run faster welcome | Goal head "Get faster", no projected finish or projections (open-goal pattern) | Showing a projected time: there is no target race |

## 8. Not done / needs a decision

1. **`profiles.goal` will now receive `'run_faster'` and `'intro'`.** No CHECK constraint shows up in `supabase/migrations/`, but I could not inspect the remote DB (and was told not to). If one exists, `saveProfile` fails non-fatally (it is caught) and the plan still builds locally.
2. **Re-plan** for Run-faster or Intro users only offers races, because the shortened flow starts at the race picker. This is the same open product question as General fitness (`AUDIT_REPORT.md` §7.3).
3. **Plan-adaptation banner copy and share cards** still assume a race for all open goals (`AUDIT_REPORT.md` §7.1–7.2). Not touched (service copy and untracked share work).
4. **Run-summary "next session" for Intro** falls back to the generic "Easy run — keep building your base." A walk/run-specific line would need the summary to read the materialised plan.
5. **Intro graduation.** When the program ends at 30 minutes continuous, nothing suggests the next goal (e.g. first 5K). Product call.
6. **Get back into running** and **Return from injury** are still "Coming soon" (out of scope by guardrail).
7. The reveal header for Intro still says "Peaking at N km/week" and "your biggest build week" under the typical week. The wording is accurate enough, but you may want walk/run wording there.

## 9. Manual on-device checks (hot reload; Dev Launcher `lib/main_dev.dart`)

1. **Goal page:** "Run faster" and "Intro to running" are live, with a check mark when selected. "Get back into running" and "Return from injury" still show "Coming soon" and the snackbar.
2. **Run faster, small phone (≈360×640):** experience → volume → runs → days → long run → "Your current best time". Continue should be **grey** and the amber hint visible. Scroll a wheel: Continue turns violet and the hint goes away. Tap 10K: grey again. Tap 5K: violet. Then length cards (8/12/16, verdict lines, 12 in teal) → reveal (Goal "Run faster", "Session paces Tempo … · Intervals …" fits on one or two lines, typical week shows amber Tempo + magenta Interval pills on 4+ days) → welcome ("Get faster", no PROJECTED FINISH). Home: date only, no countdown. Manage Plan: "Run faster", no GOAL RACE grid, "Plan ends". Plan overview: weeks 1–2 Base, then Build, every 4th week reduced, no Taper.
3. **Intro:** goal → "Which days work for you?" (3 pre-selected) → length (6/10/12, "Recommended: ends with 30 minutes of running") → reveal (no FINE-TUNE card; "Run 30 minutes", "3 walk/runs a week", Weekly distance, Plan length) → welcome ("Start running", "3 walk/runs a week" chip). Home Coach card / pre-run briefing for today: "Walk/Run", timeline "WARM-UP WALK 5 min", "RUN / WALK 8 × 1 min", badge "1:30 walk", "COOL-DOWN WALK 5 min", and no pace windows. Start the run: the step HUD reads "Step 2 of 3 · Run / walk — 8 × 1 min" and the verdict shows "—" (RPE-only). Log a ~28-min walk/run and check it ticks off the day (duration match). Last plan week: "30-min Run".
4. **Racer regression:** an Upcoming-race 10K plan still has 2 taper weeks, and the 4-day build weeks still have 1 quality. A General-fitness plan is unchanged (≤1 threshold a week).

## 10. Git state

`git log -1` = `0fe23aa`. No commit, amend, push, stash, reset, checkout or branch switch was run. My new untracked files: the three `lib/` files and three test files listed in §5, plus this report. Memory saved: `run-faster-and-intro-funnels-2026-10.md`, with the `MEMORY.md` index updated.
