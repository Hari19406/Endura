# 32 — Small widgets, screen 5: Plan overview + briefing

Date: 2026-12-11. Not committed.

Widgets: workout_step_timeline (Plan overview day sheet + Pre-run briefing), restart_plan_banner, plan summary card, legend, week cards, workout_step_hud (Run).

## Found at 2x and fixed
- Step timeline: the phase label ("WARM-UP", "REPEATS") and quantity ("8 × 400 m") sat in one Row with a Spacer and overflowed; zone/pace badges also overflowed on narrow phones → label and quantity share the row and shrink; badge text flexes. Regression test at 2x on 320dp.

## Clean at 2x
Summary card, legend (wraps), Manage button (48px), restart banner, step HUD, pre-run briefing tests. 1 header test fails only under the probe (summary scrolled off-screen).
