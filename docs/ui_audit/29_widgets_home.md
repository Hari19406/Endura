# 29 — Small widgets, screen 2: Home

Date: 2026-12-09. Not committed.

Widgets: coaching_insight_card, plan_adaptation_card, build_plan_hero_card (+_FeatureTag), previous_plans_section (ArchivedPlanCard), plan_complete_screen (PlanCompleteCard), glass_header_actions, unlock_training_bottom_sheet.

## 2x text probe
Existing tests (coaching insight, adaptation, header actions, workout card, home refresh) pass at 2x. New `test/widgets/home_widgets_large_text_test.dart` covers the three widgets no test reached (320dp and 375dp, 2x).

## Fixed
- Hero feature tags ("Schedule-friendly"…), archived-plan "N weeks · type" line, and the PLAN COMPLETE badge overflowed → text now shrinks/wraps.

## Clean
No text <11px, no hex colours, tap areas already announced (InkWell/Tappable/Semantics) after audit 27.
