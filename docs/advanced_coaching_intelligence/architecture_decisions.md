# Advanced Coaching Intelligence — Architecture Decision Document

Status: **PROPOSED — awaiting approval.** No code has been changed.
Date: 2026-10-12. Based on the coaching-engine audit of the same date.

V1 guardrails, which every section below follows:
- Coaching is rule-based and explainable.
- There is no readiness, fatigue or training-load score.
- Nothing bypasses `VdotAdaptationGuard`.
- Missing data is never assumed to exist.
- Every rule is deterministic and testable with the plan simulator.

---

## 1. Current problems (by impact)

| # | Problem | Evidence | Impact |
|---|---|---|---|
| P1 | **Two missed-session / plan-change engines** that use different rules and thresholds | `PlanAdaptation.reconcile` (lib/engines/plan/plan_adaptation.dart: shortfall 0.80 → scale 0.88, overshoot 1.15, not wired up) vs `PlanAdaptationService` (lib/services/plan_adaptation_service.dart: 0.82 / 0.70 / 1.09 ceiling, wired to the Home banner) | Two engines give two answers to one situation, and any future rule has two places to live |
| P2 | **The progression decision changes nothing** | `EngineRuntime._computeDecisionFromMemory` → `weeklyProgressionDecision` is read only by `CoachMessageBuilder` to pick the label "progressing / holding / stepping back". Ladders advance on a fixed 3-week schedule inside `PlanMaterializer` | Max says "progressing" or "stepping back" while the workouts stay exactly the same. This is the biggest gap in honest explanation |
| P3 | **vDOT calibration ignores context** | `_calibrateVdot` compares raw work pace with the plan's `expectedPaceSecPerKm`. It ignores GAP, elevation and weather, even though `runs.gap_average_pace`, `elevation_gain` and `weather_json` are stored. Easy runs count as evidence | A hot or hilly run can push vDOT down. Running easy days too fast can push it up |
| P4 | **Several copies of the same truth** | **vDOT:** memory, `profiles.vdot_score`, prefs `vdot_score` / `vdot_before_plan`, `MaterializedPlan.builtFromVdot`. **RPE:** `runs.rpe`, `DayCompletion.rpe`, `EngineMemory.recentRpeEntries` (last 5). **Phase:** `EngineMemory.currentPhase` comes from `PhaseEngine.fromRunCount`, while the race plan has its own calendar phase | Different screens can disagree, and fixing one copy leaves the others stale |
| P5 | **The progression signal is degraded** | `weeklyDowngradeCount` is always 0 because the pre-run check is off (`enableReadinessPaceAdjustment = false`). `_isRpeTrendIncreasing` compares the last and first of 3 RPEs with no workout type, so easy RPE 4 followed by interval RPE 8 counts as "rising" | P2's label is computed from noise |
| P6 | **"Missed" means different things in different places** | `PlanAdaptationCoordinator.detect` treats *any* logged run on a date as done. Compliance only counts linked runs (`enableAutoRunMatching = false`) | A free run can block the missed-session prompt while the plan day still shows as not done |
| P7 | **Decisions are never shown** | Both engines write `MaterializedPlan.adaptationLog`, but no screen renders it. `VdotShiftReason` (why a vDOT change was applied or blocked) only goes to `debugPrint`. The vDOT change is shown only on Plan Complete | The athlete can't see why paces changed, and we can't audit decisions in the field |
| P8 | **State updates can be left half-done** | `EngineRuntime.processRun` swallows every error. Memory and plan are saved separately. `AdaptationCoordinator._running` silently skips concurrent calls | A nudge can be banked but never evaluated. A vDOT change can be saved without the plan being re-priced |
| P9 | **`vdotIsProvisional` is cleared without evidence** | The first weekly check sets `vdotIsProvisional: false` unconditionally | The UI claims confidence the data doesn't support |
| P10 | **Dead or legacy logic** | `WorkoutSelector`, `WeeklyBudget`, `AbsenceDetector`, `applyWeekRollover`, `training_snapshots` (acute/chronic load and ACWR, nothing reads it), `lastReadinessScore`. Legacy `WeeklyGenerator` → `activePlan` still runs on Home | Confusing places where the new layer might be wired in by mistake, plus an ACWR table that conflicts with the V1 scope |
| P11 | **Analytics are not connected to coaching** | HR, HR zones, cadence, GAP, weather, best efforts, observed VDOT, trends and matched runs are all display-only | A missed opportunity, but deliberately low priority (see D3) |

---

## 2. Proposed decision layer

### 2.1 Shape

```
EVIDENCE (read-only)     →  VALIDATION        →  RULES (pure)   →  ARBITER        →  DECISIONS     →  EFFECTORS (existing)
RunEvidence, PlanContext    quality flags per     named, versioned   priority +        CoachingDecision  PlanStore, VdotGuard path,
EngineMemory snapshot       field, never filled   rule functions     conflict rules    + explanation     CoachMessageBuilder, DecisionLog
```

The whole layer is pure Dart with no I/O. One coordinator loads the inputs and hands decisions to the existing effectors.

### 2.2 Evidence inputs (all already persisted)

- **`RunEvidence`**, one per run, built from a `runs` row:
  - distance, moving time, whole-run pace, work pace (`WorkPaceCalculator`)
  - `gap_average_pace`, `elevation_gain`
  - `avg_heart_rate`, plus HR zones via `HrAnalytics` when track samples exist
  - `weather_json`
  - `rpe`
  - `scheduled_day_id` (plan link)
  - plan-day intent and expected pace from `MaterializedDay`
- **`PlanContext`**:
  - current week number and calendar phase (`RacePlan.currentWeek`)
  - taper flag (`VdotAdaptationGuard.isInTaper`)
  - planned vs completed days (`DayCompletion`, skipped flags)
  - weeks to race
- **`EngineMemory` snapshot**: read-only, including `vdotScore`, `pendingVdotNudge`, `vdotAtPlanStart` and `lastVdotUpwardShiftDate`.
- **Optional, read-only**: `ObservedPerformance` (best-effort VDOT), used only as described in D3.

### 2.3 Evidence-quality validation

Each field is marked **usable** or **unusable, with a reason**. Unusable fields are dropped, never defaulted.

| Field | Usable when | Otherwise |
|---|---|---|
| Work pace | track samples cover ≥ 50 % of planned work (the existing `_minCoverage`), pace 120–1800 s/km | rule skipped, reason `insufficient_gps` |
| GAP | stored and non-null | fall back to raw pace **only for flat runs** (elevation gain below a threshold to be agreed); else `hilly_no_gap` |
| Weather | `weather_json` present | "heat-unknown". Pace evidence is still allowed but labelled lower-confidence |
| HR | `HrAnalytics.isValidBpm`, sufficient coverage | HR never used. **Absence is never "normal HR"** |
| RPE | 1–10, not a free run | rule needing RPE is skipped |
| Plan link | `scheduled_day_id` or a linked `DayCompletion` | the run is "unplanned": it counts toward volume but is **never vDOT evidence** |

### 2.4 Coaching rules (initial catalogue, all deterministic)

Each rule has an `id`, a `version`, its inputs, a threshold, an outcome, and an explanation template.

| Rule | Fires when | Proposes |
|---|---|---|
| R-PACE-UP | A linked threshold session (aerobicBase only if D3 option C is approved) has usable work pace at least X s/km faster than expected **and** RPE ≤ 5 | `VdotNudgeProposal(+1)` |
| R-PACE-DOWN | A linked session has usable work pace at least X s/km slower **and** RPE ≥ 7 **and** the run is neither hot nor hilly-without-GAP | `VdotNudgeProposal(−1)` |
| R-MISSED-BLOCK | ≥ 3 consecutive linked sessions missed (one shared definition of "missed") | `PlanChangeProposal(returnToTraining)` |
| R-VOLUME-DRIFT | Completed volume is below / above planned volume over the last 2 full weeks | `PlanChangeProposal(volumeScale)` |
| R-PROGRESSION | See D4. The weekly hold/progress/regress decision is computed from **completion + RPE grouped by intent** | `ProgressionProposal` or label only |
| R-EXPLAIN-ONLY | Evidence existed but was rejected (e.g. heat, GPS) | an `Insight` with no state change ("Your tempo was slower, but it was 31 °C — no pace change.") |

### 2.5 Conflict resolution and priority

Proposals are resolved in this fixed order:
1. **Safety / plan integrity:**
   - never edit frozen or completed weeks;
   - keep hard/easy separation and the 3:1 cutback pattern (existing `PlanAdaptation` invariants).
2. **Taper lock:** no vDOT rise and no volume increase.
3. **Return-to-training:** a missed-block proposal overrides volume-drift and progression for its window.
4. **Adherence (volume):** applied before fitness (pace).
5. **Fitness (vDOT):** always through `VdotAdaptationGuard`. At most ±1 per weekly evaluation.

Tie-breaks:
- When one proposal increases load and another decreases it, the **decrease wins**.
- Each cycle allows at most one structural plan change and one pace change. This matches the existing `PlanAdaptation` bound.
- A suppressed proposal is still logged, with `outcome: suppressed_by(<rule>)`.

### 2.6 Decision outputs

`CoachingDecision`:
- `id`
- `ruleId@version`
- `type`: `vdotNudge | planChange | progression | insight`
- `scope` (run / week / plan)
- `evidenceRefs` (run ids, week numbers)
- `qualityFlags`
- `outcome`: `proposed | applied | blocked(reason) | suppressed | awaitingConsent | declined`
- `requiresConsent`
- `explanation`

The layer **only proposes**. Applying a proposal is always done by the existing effectors.

### 2.7 Human-readable explanations

- Explanations are template-based and filled only from evidence that was actually used. No free-form text, no invented numbers.
- Each explanation has three parts: **what changed → evidence → what happens next.** Example: "Paces eased by one step. Your last two threshold runs were ~12 s/km slower than target at RPE 8. Next week's tempo targets reflect this."
- Blocked and suppressed outcomes get explanations too, e.g. "No pace change during taper."
- Coach is "Max". The tone follows the existing `CoachMessageBuilder` copy.

### 2.8 Integration with the existing engine

| Hook | Existing site | Layer role |
|---|---|---|
| After a run | `_finaliseRun` → `EngineRuntime.processRun` | Builds `RunEvidence` and replaces `_calibrateVdot`'s inline thresholds. Its output is **still only** a change to `pendingVdotNudge`, so the weekly evaluation in `EngineRuntime` → `VdotAdaptationGuard` → `AdaptationCoordinator(paceOnly)` stays unchanged |
| On app open | Home's adaptation banner (`PlanAdaptationCoordinator.detect`) | Missed-block / volume proposals use the same consent card |
| Display | Coach card, pre-run briefing, a new decision history list | Reads the decision log only |

`PlanMaterializer`, `WeekResolver`, `WorkoutResolver`, `RacePlanBuilder` and `VolumeModel` stay untouched.

---

## 3. Architectural decisions

### D1 — Single plan-adaptation engine ★ priority

| Option | Pros | Cons |
|---|---|---|
| A. Keep `PlanAdaptation` (engines/plan) and retire `PlanAdaptationService` | Strong invariants (frozen weeks, hard/easy rules, one structural change per call), covers missed-key + volume-drift + pace re-pricing, already the paceOnly path | Not wired up yet. No return-to-training (layoff) logic. No user-facing explanation text |
| B. Keep `PlanAdaptationService` and retire `PlanAdaptation` | Live and consent-based, Daniels-style layoff windows, already writes Max's explanation | No volume drift. Its own pace rewrite duplicates the pace re-pricing. Weaker invariants |
| **C. Merge: `PlanAdaptation` becomes the single pure engine and absorbs the service's layoff windows and explanation text. The service shrinks to a thin consent adapter** | One set of thresholds, one invariant set, one pace path; keeps the live UX | Needs a careful migration plus simulator and golden coverage |

**Recommend C.**
- **Consequences:** All structural edits go through one pure function. The thresholds (0.80/0.88 vs 0.82/0.70) must be reconciled into one table, which needs approval. The banner UX is preserved.

### D2 — Source of truth for vDOT, RPE and phase ★ priority

| Data | Options | Recommend | Consequence |
|---|---|---|---|
| vDOT | (a) `EngineMemory.vdotScore` canonical, the others are read-only mirrors; (b) `profiles.vdot_score` canonical | **(a)** | `profiles.vdot_score` becomes a write-through mirror. The prefs `vdot_score` copy is retired. `vdot_before_plan` is replaced by `vdotAtPlanStart`. `builtFromVdot` stays as "what this plan was priced at", which is a different concept |
| RPE | (a) `runs.rpe` canonical, with memory and `DayCompletion` derived; (b) keep three writes | **(a)** | `recentRpeEntries` becomes a cache rebuilt from runs, so it is no longer capped and lost. Intent-aware RPE queries become possible |
| Phase | (a) `RacePlan.currentWeek().phase` canonical (calendar); (b) `PhaseEngine.fromRunCount` | **(a)**; run-count phase only when there is no race plan, which is out of scope for V1 | Retire `currentPhase` as stored state, together with the legacy `WeeklyGenerator` path |

### D3 — How fitness evidence may influence vDOT ★ priority

| Option | Pros | Cons |
|---|---|---|
| A. Status quo: raw work pace on easy + threshold runs | Already working | Heat, hill and easy-day bias (P3) |
| **B. Linked threshold-type sessions only, evidence validated (GAP when hilly, heat suppresses downward nudges, minimum GPS coverage); easy runs excluded** | Higher-signal evidence, explainable, still one ±1 nudge through the guard | Fewer nudges. Beginners with few quality sessions adapt more slowly |
| C. B plus validated easy runs as **downward-only** evidence (RPE ≥ 7 at easy pace) | Catches over-estimated vDOT for beginners | More rules; easy RPE is noisy |
| D. Best-effort / observed VDOT feeds the nudge | Uses real race-like data | Best efforts include unintended or partial efforts. Risk of analytics driving vDOT, which needs an explicit reconciliation design |

**Recommend B, with C as an approvable extension.** Observed VDOT (D) stays **display-only**.
- **Hard boundary:** the only evidence input to vDOT is `pendingVdotNudge`. That is the single entry point, and it always passes through `VdotAdaptationGuard`. Analytics may only *annotate* a decision, never raise or lower vDOT directly.
- **Consequences:**
  - `vdotIsProvisional` is cleared only after at least N accepted evidence events (N to be agreed).
  - When observed VDOT and engine vDOT diverge by more than a threshold, the app may show an *insight* ("Your recent 5K suggests faster paces — keep logging threshold runs") with no change to state.

### D4 — Should progression logic actually change workouts? ★ priority

| Option | Pros | Cons |
|---|---|---|
| A. Remove the label: ladders stay time-based, no "progressing/stepping back" copy | Honest, zero risk | Loses an engagement surface |
| **B. Keep the time-based ladder; the decision may only *hold* (pause the ladder one week) or *regress* (one rung back) future weeks. "Progress" means the schedule continues as planned. Inputs: completion % + RPE grouped by intent. The downgrade-count signal is removed** | The label becomes truthful. Changes only reduce load, so they are safe. Fits PlanAdaptation's "forward-only, bounded" invariants | Requires re-materialising future quality slots, so it needs simulator coverage |
| C. Full closed loop (progress can accelerate the ladder) | Most adaptive | Raises load automatically, which conflicts with conservative V1 |

**Recommend B.**
- **Consequences:**
  - The ladder state must be applied to future weeks through the single engine from D1.
  - Copy changes: "stepping back" only appears when a regression was actually applied.
  - The pre-run downgrade input is removed from the rule.

### D5 — Athlete consent vs automatic adaptation ★ priority

| Change type | Recommend | Rationale |
|---|---|---|
| Pace re-price after a guarded vDOT shift | **Automatic + notified** (log entry + Coach card) | Already live, bounded (±1/week, guard), reversible by later evidence |
| Progression hold / regress (D4-B) | **Automatic + notified** | Only reduces load, one step, future weeks only |
| Missed-block / return-to-training | **Consent required** (existing banner) | Structural; the athlete may know context we don't |
| Volume drift scale-down | **Consent required** | Structural and visible in weekly km |
| Any load *increase* beyond the plan | **Not allowed in V1** | Conservative scope |
| Insights (no state change) | Shown, no consent | Information only |

- **Consequences:**
  - A declined proposal is logged as `declined` and not re-asked for the same evidence. This reuses the existing `rangeKey` pattern.
  - Automatic changes always appear in the decision history.

### D6 — Storing and displaying decisions and explanations ★ priority

| Option | Pros | Cons |
|---|---|---|
| A. Extend `MaterializedPlan.adaptationLog` | Already persisted and synced via `materialized_plans` | Tied to one plan; lost or archived on Remove Plan; no vDOT/insight entries |
| **B. A dedicated `coaching_decisions` log (local + Supabase), one row per `CoachingDecision`, including blocked and suppressed ones. `adaptationLog` keeps only plan-structural receipts, linked by id** | Survives across plans, auditable, can be queried for support and tuning, covers vDOT and insight decisions | New table and migration (via `supabase migration new` + `db push`, idempotent) |
| C. Analytics events only (PostHog) | Cheap | Not visible to the athlete, not durable app state |

**Recommend B.** Also emit PostHog events for each decision via `AnalyticsService`.
- **Display:**
  1. the latest applied or awaiting decision on the Coach card;
  2. a "Why did my plan change?" history list (Manage Plan);
  3. pre-run briefing note when today's targets changed.
- **Consequences:** a schema change and a sync path, and a privacy review, since the log contains RPE/HR-derived explanations.

### D7 — Single definition of "missed" / "completed"

- **Options:** (a) any run on the date counts; (b) only linked runs count (compliance definition).
- **Recommend (b),** with an "unlinked run on this date" hint in the missed-block prompt.
- **Consequence:** `PlanAdaptationCoordinator.detect` and compliance agree. Free runs never cancel or satisfy plan days silently.

### D8 — Pre-run check

- **Options:** keep it off and remove it from all rules; or re-enable it as a consent-free volume reducer.
- **Recommend:** keep it off. Remove `weeklyDowngradeCount` from progression rules. Leave `PreRunScaler` dormant behind its flag.
- **Consequence:** no subjective readiness input in V1, consistent with "no readiness score".

### D9 — Evidence quality thresholds

- These need numeric approval:
  - pace delta X (currently 10 s/km);
  - "hilly" elevation threshold;
  - "hot" threshold (reuse the `WeatherScaler` table bands);
  - minimum HR coverage;
  - N events before `vdotIsProvisional = false`.
- **Recommend:** start from the existing constants and validate them with the plan simulator before shipping.

### D10 — Transactional consistency

- **Options:** keep fire-and-forget; or a single `CoachingStateCommit` that saves memory, plan and decisions in order, with retry and an "incomplete" flag.
- **Recommend the latter.**
- **Consequence:** half-applied updates (P8) are detected and retried on the next app open instead of being swallowed.

---

## 4. Competitor benchmarking requirements

These are research questions only. Nothing below is a claim about any product. Answers must come from public documentation, help-centre articles or hands-on testing, with sources cited.

Products to examine: **Runna, Garmin Coach / Garmin daily suggested workouts, COROS training plans, Nike Run Club guided plans, TrainingPeaks / Final Surge, Strava (training features), McMillan Running, Polar running program.**

| Capability | What to learn (observable behaviour only) |
|---|---|
| Pace re-calibration | Do target paces change during a plan? How often? Is it announced, and can the athlete override it? |
| Explanation UX | Does the app show *why* a workout or pace changed? Where (card, history, notification)? How much detail? |
| Consent model | Which changes apply automatically, and which ask the athlete first? Can changes be undone? |
| Missed workouts | What happens after 1, 3 or 7+ missed days: shift, drop, rebuild, or ask? |
| Free / unplanned runs | Do unplanned runs count toward plan compliance or fitness estimates? |
| Environment | Is heat, humidity or elevation reflected in targets or in post-run evaluation? |
| Fitness estimate display | Is a fitness number (VDOT, race prediction) shown? Is it separate from training paces? |
| Progression visibility | Is "you're progressing / holding back" communicated, and is it tied to real workout changes? |
| Subjective input | Is RPE or "how did it feel" collected? Does visible behaviour change because of it? |
| Taper behaviour | Do pace or volume adjustments stop near race day? |

Deliverable: a comparison table (capability × product × observed behaviour × source link), reviewed before D3, D4, D5 and D6 are finalised. Internal algorithms must not be inferred from observed behaviour.

---

## 5. Implementation boundaries

**Preserve (working, no behaviour change):**
- The plan-generation pipeline: `RacePlanBuilder` → `PlanMaterializer` → `WeekResolver` / `HardDayPlanner` / `WorkoutResolver`.
- `VolumeModel` / `RaceArchetypeEnvelope`.
- `PlanStore` persistence and sync.
- `VdotAdaptationGuard` and the weekly evaluation in `EngineRuntime`.
- `WorkPaceCalculator`.
- `AdaptationCoordinator(paceOnly)`.
- `WeatherScaler` display-pace easing.
- The Home banner consent UX.
- All analytics modules (display paths).
- Observed Performance staying separate from training.

**Consolidate (refactor, behaviour-preserving first):**
- Merge `PlanAdaptation` and `PlanAdaptationService` into one engine (D1).
- One source of truth for vDOT, RPE and phase (D2).
- One definition of "missed" (D7).
- Rewrite the progression rule (D4) and drop the downgrade signal (D8).
- Clear `vdotIsProvisional` only on evidence.
- Remove dead code: `WorkoutSelector`, `WeeklyBudget`, `AbsenceDetector`, `applyWeekRollover`, `lastReadinessScore`, the legacy `WeeklyGenerator` / `activePlan` path, and `training_snapshots`. Dropping that table needs its own local DB migration and is ACWR-related, so it is out of V1 scope.

**New decision-layer components:**
- `RunEvidence` / `PlanContext` builders
- evidence-quality validator
- rule registry (versioned rules)
- arbiter
- `CoachingDecision` model
- explanation templates
- `coaching_decisions` store
- decision history UI and Coach-card surface
- `CoachingStateCommit`

**Deferred (explicitly not in this phase):**
- readiness, fatigue or training-load scores (including ACWR)
- HR-based intensity or drift rules
- cadence coaching
- best-effort → vDOT reconciliation
- automatic load increases
- pre-run check re-enable
- adaptive coaching for explore/no-race mode
- any ML or opaque model

---

## Approval checklist

- [ ] D1 — Merge into `PlanAdaptation` (option C), including the unified threshold table
- [ ] D2 — Canonical: `EngineMemory.vdotScore`, `runs.rpe`, calendar phase
- [ ] D3 — Validated linked threshold evidence only (B); decide on the C extension
- [ ] D4 — Progression may only hold or regress future weeks (B)
- [ ] D5 — Consent matrix as listed
- [ ] D6 — Dedicated `coaching_decisions` log + three display surfaces
- [ ] D7–D10 — Missed definition, pre-run off, thresholds, commit model
- [ ] Competitor benchmark completed before D3–D6 are finalised
