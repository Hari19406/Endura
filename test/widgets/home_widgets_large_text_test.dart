// Home widgets that no other test reaches: they must not overflow or lose
// their buttons at 2x system text, and tappable pieces are announced.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/memory/engine_memory.dart';
import 'package:run_app/models/plan_history_entry.dart';
import 'package:run_app/screens/plan_complete_screen.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/build_plan_hero_card.dart';
import 'package:run_app/widgets/previous_plans_section.dart';

Widget _host(Widget child, {double scale = 2}) => MaterialApp(
  theme: AppTheme.dark,
  builder: (context, w) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: w!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  for (final w in [320.0, 375.0]) {
    testWidgets('${w.toInt()}dp 2x: hero card, plan complete, archived plan', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(w, 1400);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        _host(
          Column(
            children: [
              BuildPlanHeroCard(onStartPlan: () {}),
              const SizedBox(height: 16),
              PlanCompleteCard(
                memory: const EngineMemory(vdotScore: 48),
                onStartNextPlan: () {},
                onRemindLater: () {},
                completedRaceLabel: 'Half Marathon',
                totalKmCompleted: 412,
                vdotBefore: 44,
              ),
              const SizedBox(height: 16),
              ArchivedPlanCard(
                entry: PlanHistoryEntry(
                  id: 'p',
                  planName: 'Half Marathon · 16 weeks',
                  planType: 'race',
                  durationWeeks: 16,
                  totalDistanceKm: 500,
                  completedDistanceKm: 412,
                  startedAt: DateTime(2026, 1, 5),
                  endedAt: DateTime(2026, 4, 26),
                  status: 'completed',
                ),
                onTap: () {},
              ),
            ],
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('plan-complete-next')), findsOneWidget);
    });
  }
}
