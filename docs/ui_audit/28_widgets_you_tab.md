# 28 — Small widgets, screen 1: You tab

Date: 2026-12-09. Not committed.

Widgets: athlete_profile_header, week_hero_card (+week_nav_arrow), consistency_card, records_card, trends_card, weather_performance_card, observed_performance_card, achievement_tile, shoe_locker_view, shoe_edit_sheet, stats_card (shared header/chip/link).

## Method
New opt-in large-text probe: `flutter test --dart-define=TEXT_SCALE=200 <paths>` (test/flutter_test_config.dart) runs any test at 2x system text, so existing suites double as overflow checks.

## Found (2x text) and fixed
- Card headers (`StatsCardHeader`) overflowed when a link/control sat beside the label → min-height 44 instead of fixed, trailing shrinks at large text; `StatsLink` text can shrink.
- Trends: four range buttons beside the title overflowed → own row at large text, tighter segments, scale-down fallback; metric selector and segments grow instead of clip.
- Shoe locker "Add a shoe" button overflowed → text flexes.
- `StatsChip` (Best Effort / weather chips) not announced as button/selected → fixed.
- Shoe sheet Save was a bare 40px GestureDetector → 48px `Tappable`.

## Clean
No text under 11px, no hex colours (except intentional achievement medal and chart tokens), records/consistency/week hero/observed/weather/profile header showed no overflow at 2x.

## Note
8 `stats_layout_test` and 2 weather tests fail ONLY under the 2x probe because the test taps a control scrolled off-screen at that size; not app bugs.
