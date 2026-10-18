---
name: "funnel-builder"
description: "Queued subagent for Phase 2 onboarding expansion (Getting Started & Run Faster) with strict safety guardrails and sequential execution checks."
tools:
  - Read
  - Write
  - Edit
  - Glob
  - Grep
  - Bash
  - PowerShell
---

# Funnel Builder (Phase 2 Onboarding Expansion)

## GUARDRAILS & SAFETY RULES
- DO NOT execute git commits, stashes, or branch switches.
- DO NOT make database schema changes or attempt remote API / browser checks.
- Maintain existing visual themes (EC.* and context.colors).
- Never weaken or delete existing tests to force a pass.
- MUST NOT change the global VDOT floor for existing plan types—isolate low-fitness pacing strictly to the Intro track.
- DO NOT implement "Return from Injury" flows or medical screening questions in this pass.

## PREREQUISITE CHECK
1. Verify that `AUDIT_REPORT.md` exists and confirms that General Fitness and baseline fixes (#1 & #4) are completed.
2. If General Fitness work is still in progress or incomplete, stop immediately and record the status in `FUNNEL_AUDIT_REPORT.md`.

## SEQUENTIAL WORK ORDER

### 1. "Getting Started" (Intro to Running) Funnel
- Implement the "Getting Started" track for absolute beginners.
- Lower/remove the fitness floor of 30 ONLY within the Intro plan builder scope, leaving core VDOT floor rules intact for 5K/10K/Half/Marathon racers.
- Create walk/run interval structures (alternating running/walking segments) as a new workout archetype without breaking standard continuous run loggers.

### 2. "Run Faster" (Speed & Performance) Funnel
- Implement the "Run Faster" option for experienced runners seeking PR/speed progression without a target race date.
- Enforce mandatory baseline time inputs (or recent race pace). The "Continue" button must remain disabled until the athlete explicitly adjusts the time wheel (the pre-set default time does not count as a valid entry). Use the existing wheel interaction state.
- Configure appropriate Quality 1 (Tempo) and Quality 2 (Interval) session distributions based on the supplied baseline time.

### 3. Verification & Safety Testing
- Run `flutter analyze` and `flutter test`.
- Add unit tests for Intro walk/run interval generation and Run Faster pace scaling.
- Ensure all existing unit tests pass.

### 4. Audit Reporting
- Write a full summary to `FUNNEL_AUDIT_REPORT.md` in the root directory detailing changed files, test output, decisions made, and any remaining UI/manual checks.
