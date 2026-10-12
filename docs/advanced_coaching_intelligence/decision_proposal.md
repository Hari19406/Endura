# Advanced Coaching Intelligence — Decision Proposal (D1–D10)

Status: **PROPOSAL — not approved.** No code changes.
Date: 2026-10-12.
Inputs: `architecture_decisions.md` (problems, options) and `competitor_benchmark.md` (cited evidence).

**Labels**
- **[B]** — supported by documented competitor behaviour (see the benchmark for sources).
- **[E]** — our own product judgement, with no competitor precedent.

Competitor behaviour is supporting evidence only. It is not a reason in itself.

**Unchanged constraints**
- No readiness, fatigue or training-load score.
- Evidence only reaches vDOT through `pendingVdotNudge` → `VdotAdaptationGuard`.
- Missing data is never assumed.
- All rules are deterministic and testable with the plan simulator.

---

## D1 — Single plan-adaptation engine
- **Recommend:**
  - Merge both engines into `PlanAdaptation`, the pure engine. It absorbs `PlanAdaptationService`'s layoff windows and Max's explanation text.
  - The service shrinks to a thin layer for the existing "Review & Accept" banner. [E]
- **Rationale:** One set of thresholds, one set of invariants, one place to put rules.
- **Risks:**
  - Migrating behaviour of the live banner.
  - Reconciling the two threshold tables (0.80/0.88 vs 0.82/0.70).
  - Needs simulator and golden-test coverage.
- **Depends on:** D7, D9.

## D2 — Single source of truth for vDOT, RPE and phase
- **Recommend:**
  - **vDOT:** `EngineMemory.vdotScore` is canonical. `profiles.vdot_score` becomes a mirror. The prefs `vdot_score` and `vdot_before_plan` keys are retired; `vdotAtPlanStart` takes over.
  - **RPE:** `runs.rpe` is canonical. Memory and `DayCompletion` copies are derived from it.
  - **Phase:** the race-plan calendar is canonical. The run-count phase and the legacy `WeeklyGenerator` / `activePlan` path are retired. [E]
- **Rationale:** Removes disagreement between screens. Lets rules read RPE by workout type.
- **Risks:**
  - Existing users need a one-time rebuild of their RPE history.
  - Plan Complete must switch to `vdotAtPlanStart`.
- **Depends on:** none. **Foundation for D3, D4 and D10.**

## D3 — Evidence requirements and vDOT calibration
- **Recommend option B (tightened).** A run is a *qualifying signal* only when all of these hold:
  1. **Session type:** linked to the plan with intent threshold, vo2max or raceSpecific. Easy runs are excluded. [B: Runna counts only intervals, tempo and time trials]
  2. **Excluded runs:** free and manual runs never count. [B: Runna, Polar]
  3. **Pace quality:** valid work pace with ≥ 50 % coverage (existing `WorkPaceCalculator` rule).
  4. **RPE agrees:** ≤ 5 for a *faster* signal, ≥ 7 for a *slower* signal (existing gates).
  5. **Heat:** suppresses *slower* signals only. Faster-in-heat still counts. Missing weather means the run counts but is flagged lower-confidence. [E; the "heat adjusts targets, not fitness" framing has support in Runna's heat article]
  6. **Hills:** compare GAP instead of raw pace. A hilly run with no GAP is suppressed. [E]
  7. **No signal case:** a qualifying session within ±pace delta is a *neutral* signal.
- **Unchanged:**
  - At most ±1 per weekly evaluation, always through `VdotAdaptationGuard`.
  - Observed / best-effort VDOT stays display-only.
  - `vdotIsProvisional` is cleared only after N accepted evidence events (D9).

### D3.1 Trend rule (PROVISIONAL — pending simulation, see D9)
- **Window:** qualifying signals from the **last 21 days**, capped at the **4 most recent**.
  - Signals older than 21 days drop out regardless of the cap.
- **A trend exists when all of these hold:**
  - ≥ 2 signals in the same direction;
  - **0** opposing signals;
  - same-direction signals are ≥ half of the qualifying signals in the window. This stops a run of neutral sessions from being outvoted by two outliers.
- **Opposing signals:** any opposing signal in the window blocks a trend in *either* direction. Two faster and one slower means no change. Opposing signals age out of the window normally; nothing cancels them early.
- **Repeated runs:**
  - At most **one signal per plan day**. If several runs are linked to the same scheduled day, only the latest linked run counts.
  - At most **one signal per calendar day**.
  - Re-processing the same run id never adds a signal (D10 idempotency).
  - If a run's link or RPE is edited, its signal is recomputed, not added twice.
- **After a weekly evaluation:**
  - **Proposal created (applied, declined or expired-and-closed, see D5):** the signals it used are marked *consumed* and cannot support another proposal.
  - **Guard blocked the change** (taper lock, cooling-off period, gain cap): signals are **not** consumed and age out naturally. The block is logged (D6).
- **Mechanism change to flag:**
  - Today each run banks ±1 into `pendingVdotNudge`.
  - Under this proposal, runs record signals; at the weekly evaluation the trend rule writes at most ±1 into `pendingVdotNudge` just before the guard.
  - `pendingVdotNudge` stays the only entry point.
- **Risks:**
  - Slower adaptation, especially with ≤ 1 quality session a week. Such athletes may never reach 2 signals in 21 days.
  - An over-estimated onboarding vDOT could persist longer.
  - Mitigation: manual race-time edit. [B: Runna]
- **Depends on:** D2, D7, D9; D5 decides how a resulting change is applied.

## D4 — Progression: hold / step back only
- **Recommend:**
  - The workout ladder keeps advancing on its fixed schedule by default.
  - A weekly evaluation per workout type may only **hold** it or **step it back**. [E; closest precedent: Polar's four-weekly up / same / down recommendation [B]]
  - Runs at week rollover. Skipped in taper and cutback weeks.
- **Rules (provisional, D9):**
  - **Hold** that type next week if, in the past week, a linked session of that type was missed, or was below 80 % of planned distance, **or** had RPE ≥ 8.
  - **Step back one rung** after the hold condition is met in **2 consecutive** evaluations.
  - **Hold all types** if completion is below 70 % for 2 consecutive weeks. Return-to-training (D1) takes over if it qualifies.
- **Limits:**
  - At most 1 step back per type every 3 weeks.
  - At most 2 consecutive holds, then the schedule resumes.
  - Downgrade count removed from the inputs.
  - "Stepping back" copy appears only when a change was actually applied.
- **Risks:**
  - Rebuilding future quality slots needs simulator coverage.
  - RPE noise, hence the 2-evaluation rule.
- **Depends on:** D1, D2, D5, D9.
- **Interim if deferred:** change the coach copy so it no longer claims progression.

## D5 — Automatic pace updates vs consent
- **Recommend:** **consent by default**, with an **opt-in "Auto-apply pace updates"** setting. Applies in both directions. [B: Runna requires consent for pace and heat changes; TrainingPeaks lets athletes choose notify-only or auto-apply]
- This replaces the earlier "automatic + notified" recommendation.
- **Proposal card:** "Accept" / "Keep current paces". It shows the evidence: which sessions, how far off target, and the RPE.

### D5.1 Declined or expired proposals
**Absolute rule: a declined or expired proposal is never applied — not silently, not later, not partially.**

| Situation | Plan state | What the athlete sees | Evidence |
|---|---|---|---|
| **Declined, faster paces** | Unchanged | Brief confirmation: "Kept your current paces." | Consumed. A new proposal needs new signals. No cooling-off period starts, because nothing rose |
| **Declined, slower (eased) paces** | Unchanged | Confirmation, plus a persistent, non-blocking note on the Coach card until the next weekly evaluation: "Your recent tempo runs suggest your targets may be too fast. You kept them — if sessions feel very hard, you can ease paces anytime." It links to the same proposal (still acceptable until then) and to the manual race-time edit | Consumed after the note expires |
| **Expired (7 days unanswered), either direction** | Unchanged | One notice: "Pace review closed — your paces are unchanged." Logged `expired` | **Not consumed** — the athlete never decided. The evidence may support **one** re-proposal at the next weekly evaluation. If that one also expires, the evidence is consumed |
| **Repeated declines in the same direction** | Unchanged | After **2 declines** in the same direction, proposals in that direction pause for 4 weeks. Evidence is still logged and may appear as an insight (D6). The athlete can always act manually | — |
| **Auto-apply on** | Applied | Notice with **"Undo"** available for the rest of that week. Undo restores the previous paces and is logged `reverted`; it counts as a decline for the repeat rules | Consumed |

- **Taper:** the guard already blocks faster proposals. Slower proposals in taper follow the same consent flow.
- **Other change types:**
  - **D4 load reductions (hold / step back):** automatic + notified, with a "Keep as planned" option for the current week. [E]
  - **Structural changes** (return-to-training, volume scaling): consent always required.
  - **Load increases beyond the plan:** not allowed.
- **Risks:**
  - Stale paces when athletes ignore or decline slower proposals. This is accepted in exchange for athlete control, and mitigated by the persistent note and manual edit.
  - The guard's downward bypass now waits on the athlete.
- **Depends on:** D3, D6 (states), D10 (applying a proposal is a commit).

## D6 — Decision history, blocked decisions and insights
- **Recommend:**
  - A dedicated `coaching_decisions` log, local + Supabase (via `supabase migration new` + `db push`, idempotent).
  - **Every** decision is recorded: proposed, applied, blocked, suppressed, declined, expired, reverted.
  - `adaptationLog` keeps only plan-structural receipts, linked by id. [E]
- **Display is filtered:**
  1. **Coach card:** the latest applied or awaiting decision.
  2. **"Why did my plan change?":** applied, declined and reverted decisions.
  3. **Insights:** blocked or suppressed decisions are shown only when the athlete would expect a change (e.g. "No pace change during taper"). Maximum 1 per week. [E; no documented competitor does this — a potential differentiator, not a validated pattern]
  4. **Pre-run briefing note:** when today's targets changed.
  - Current-state status labels follow documented convention. [B: Runna Pace Status, Polar stars, TrainingPeaks compliance colours]
  - Every decision emits a PostHog event via `AnalyticsService`.
- **Risks:**
  - Schema, sync and privacy review (RPE/HR-derived text).
  - Insight fatigue.
  - Needs a retention policy.
- **Depends on:** D5 (states), D10 (the log is a commit step).

## D7 — Definition of "missed" / "completed"
- **Recommend:** only linked runs count. The missed-session prompt mentions any unlinked run on that date. [B: Runna and Polar exclude unplanned or manual data]
- **Risk:** false "missed" days for athletes who forget to link. The existing Link Activity flow mitigates this.
- **Depends on:** none. **Blocks D1 and D3.**

## D8 — Pre-run check
- **Recommend:** keep it off. Remove `weeklyDowngradeCount` from all rules. `PreRunScaler` stays dormant behind its flag. [E]
- **Deferred:** re-enabling it is a separate future decision. Runna's athlete-initiated illness flow is the reference. [B]

## D9 — Numeric thresholds (provisional until simulation)

| Threshold | Start value | Origin |
|---|---|---|
| Pace delta (work pace vs target) | 10 s/km | existing code |
| Trend window | 21 days, max 4 signals | new (D3.1) |
| Trend requirement | ≥ 2 same-direction, 0 opposing, ≥ half of window | new (D3.1) |
| RPE gates: faster / slower / hold | ≤ 5 / ≥ 7 / ≥ 8 | existing / existing / new |
| Heat suppression | `WeatherScaler` bands (~20 °C feels-like as reference) | ours; Runna documents ~20 °C for *suggestions* [B, context only] |
| "Hilly" | elevation gain ≥ 10 m/km | new |
| Work-pace coverage | ≥ 50 % | existing |
| Partial session | < 80 % of planned distance | new (D4) |
| Completion: good / poor | 85 % / 70 % | existing |
| Missed-session trigger | 3 consecutive linked sessions | existing |
| `vdotIsProvisional` cleared after | 3 accepted evidence events | new |
| Consent expiry / re-proposals after expiry | 7 days / 1 | new (D5.1) |
| Decline pause | 2 declines in the same direction → 4 weeks | new (D5.1) |

**Simulation scenarios** (plan simulator):
- consistent over-performer
- 3-week heat block
- hilly runner without GAP
- sporadic logger
- 1 quality session/week
- illness gap + return
- noisy RPE
- over-estimated onboarding vDOT
- athlete who declines every proposal
- athlete who ignores every proposal

**Pass criteria:**
- vDOT stays within the guard and drift caps.
- No +1/−1 oscillation within 3 weeks.
- At most 1 step back per type every 3 weeks.
- No change in taper.
- A declined proposal is never applied.

**Limit:** simulation proves the rules are stable, not that they are physiologically valid.

## D10 — Reliable state commits and retries

### D10.1 Current storage (verified in code)
- `EngineMemory`: one SharedPreferences JSON value (`EngineMemoryService.save`) plus a separate `updated_at` key. Cloud sync is fire-and-forget.
- `MaterializedPlan`: one SharedPreferences JSON value (`PlanStore._writeLocal`) plus `updated_at`. Supabase is best-effort. `load()` takes whichever copy is newest.
- Runs and best efforts: sqflite, which supports real transactions.
- No transaction spans SharedPreferences and sqflite, or two SharedPreferences keys.

### D10.2 Proposed commit protocol
1. **Plan the commit:**
   - From the run evidence and a snapshot of the state *before* the commit, compute all intended effects: the memory delta, the plan delta and the decision rows.
   - Write them to a `coaching_commits` journal row in **sqflite** in one transaction: `commitId = runId + commitType`, `status = pending`, intended effects stored as JSON.
   - Retries **re-apply the stored effects**. They never recompute from partly updated state, so outputs are identical on every attempt.
2. **Apply each step idempotently, in a fixed order — memory → plan → decision log:**
   - **Memory:** the new memory JSON embeds `appliedCommitIds` (a bounded list) and is written as **one value**. On retry, a step whose `commitId` is already present in memory is skipped.
   - **Plan:** same pattern — `appliedCommitIds` is embedded in the `MaterializedPlan` JSON.
   - **Decision log:** sqflite rows with deterministic primary keys (`commitId + ruleId`), inserted with `INSERT OR IGNORE`.
3. **Finish:**
   - Mark the journal `complete`.
   - On app open, and before any new commit, scan for `pending` journals and resume them.
   - After 3 failed attempts, mark the journal `failed`, report to Crashlytics, and show nothing to the athlete.
4. **Serialisation:**
   - One commit runs at a time, through a queue.
   - Concurrent requests wait instead of being dropped (this replaces `AdaptationCoordinator`'s silent `_running` skip).
   - `processRun`'s catch-all becomes "leave the journal pending and retry".
5. **Consent actions** (D5 accept, decline, undo) and weekly evaluations use the same protocol, with their own `commitId`s, e.g. `weekId + "weekly_eval"`.

### D10.3 What can and cannot be guaranteed

| Guaranteed | Not guaranteed |
|---|---|
| Each step applied **at most once** (marker in the same JSON value as the change) | **Atomic visibility across stores.** Between steps, a reader may see the new memory with the old plan. UI must tolerate this briefly |
| Deterministic retries (effects fixed at planning time) | **Durability of the last SharedPreferences write if the process is killed mid-flush.** This depends on the platform. The journal makes the commit resumable; it cannot recover a write the OS lost |
| Decision rows never duplicated (deterministic keys) | **Cloud consistency.** Memory and plan sync separately, and remote "newest wins" can restore a copy that is older or only partly committed. Needs a rule: never accept a remote copy whose `appliedCommitIds` is a subset of local |
| Pending commits resume on next launch | **Multi-device concurrency.** Two devices committing at once is out of scope for V1 (single-device assumption, documented) |
| No commit silently dropped (pending → retried → failed + reported) | Completion if the app is never reopened |

- **Option to consider (not recommended for V1):** moving memory and plan into sqflite would make all three steps one transaction. That is a larger migration, so it is deferred.
- **Risks:** more complexity in the run-summary path; the size of `appliedCommitIds` must be bounded.
- **Depends on:** D2 (canonical state), D6 (log schema). D5 consent actions use it.

---

## Settle before implementation, and what can be deferred

**Must settle first, in this order:**
1. **D2 and D7** — foundations.
2. **D10** — every write path depends on it, including the remote-restore rule.
3. **D1** — single engine and unified thresholds.
4. **D3 and D5** — including the D3.1 trend structure and the D5.1 decline / expiry behaviour.
5. **D6 schema** — D5 states and the D10 journal need tables.
6. **D9 structure** — values stay provisional until simulation.

**Safe to defer:**
- **D4 rules** — ship the copy fix first.
- **D6 insights and history UI** — log first, display later.
- **D9 final numbers** — after simulation.
- **D8** — stays off.
- **Moving memory and plan into sqflite** — not needed for V1.
- **Hands-on competitor testing** — recommended before finalising D5 card copy; not blocking.
