/// Short-plan warnings on the plan-start page: each explains why the window
/// is short and gives a recommended minimum, before the reveal / plan build.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/engines/core/vdot_calculator.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/open_goals.dart';
import 'package:run_app/onboarding/plan_length_warning.dart';
import 'package:run_app/onboarding/plan_runway.dart';

int _vdotFor(int seconds, double km) => vdotRawFromPerformance(
  timeSeconds: seconds.toDouble(),
  distanceKm: km,
)!.round();

void main() {
  group('race runway', () {
    test('a short marathon build warns, explains and recommends 16 weeks', () {
      final w = raceRunwayWarning(
        PlanRunway.resolve(goal: 'marathon', weeksAvailable: 9),
        'marathon',
      )!;
      expect(w.kind, PlanLengthWarningKind.shortRaceBuild);
      expect(w.title, 'Short build for a marathon');
      expect(w.body, contains('taper'));
      expect(w.body, contains('Recommended: 16+ weeks'));
      expect(w.recommendedWeeks, 16);
      // 9 >= the 8-week minimum: no "can't build new fitness" line.
      expect(w.body, isNot(contains('Under 8 weeks')));
    });

    test('below the minimum it says the plan only sharpens', () {
      final w = raceRunwayWarning(
        PlanRunway.resolve(goal: 'marathon', weeksAvailable: 6),
        'marathon',
      )!;
      expect(w.body, contains('Under 8 weeks'));
    });

    test('a matched or surplus runway does not warn', () {
      for (final weeks in const [16, 18, 24]) {
        expect(
          raceRunwayWarning(
            PlanRunway.resolve(goal: 'marathon', weeksAvailable: weeks),
            'marathon',
          ),
          isNull,
          reason: '$weeks weeks',
        );
      }
    });
  });

  group('open-goal block', () {
    test('nothing picked yet: no warning', () {
      expect(openBlockWarning(OpenGoal.intro, null), isNull);
    });

    test('recommended or longer: no warning', () {
      for (final g in OpenGoal.all) {
        for (final w in g.planWeeks.where((w) => w >= g.recommendedWeeks)) {
          expect(openBlockWarning(g, w), isNull, reason: '${g.key} $w');
        }
      }
    });

    test('every shorter-than-recommended option warns with the minimum', () {
      for (final g in OpenGoal.all) {
        for (final w in g.planWeeks.where((w) => w < g.recommendedWeeks)) {
          final warning = openBlockWarning(g, w)!;
          expect(warning.kind, PlanLengthWarningKind.shortOpenBlock);
          expect(warning.recommendedWeeks, g.recommendedWeeks);
          expect(
            warning.body,
            contains('Recommended: at least ${g.recommendedWeeks} weeks.'),
          );
        }
      }
    });

    test('intro explains where a 6-week plan stops and why', () {
      final w = openBlockWarning(OpenGoal.intro, 6)!;
      expect(w.title, 'Short walk/run plan');
      expect(w.body, contains('8-minute runs'));
      expect(w.body, contains('niggles'));
    });

    test('run faster counts the full speed weeks of an 8-week block', () {
      // Weeks 1-2 base; 3, 5, 6, 7 build; 4 and 8 are cutbacks.
      final w = openBlockWarning(OpenGoal.runFaster, 8)!;
      expect(w.body, contains('about 4 full speed weeks'));
    });
  });

  group('ambitious target', () {
    final current = _vdotFor(115 * 60, 21.0975); // 1:55:00 half

    PlanLengthWarning? warn({
      int? target,
      bool provisional = false,
      String exp = 'intermediate',
      int weeks = 12,
    }) => targetGapWarning(
      goal: 'half_marathon',
      targetSec: target,
      currentVdot: current,
      currentVdotProvisional: provisional,
      experienceBridged: exp,
      weeks: weeks,
    );

    test('a reachable target does not warn', () {
      expect(warn(target: 112 * 60), isNull); // 1:52:00
    });

    test('a big jump warns with the gap, typical gain and advice', () {
      final w = warn(target: 100 * 60)!; // 1:40:00
      expect(w.kind, PlanLengthWarningKind.ambitiousTarget);
      expect(w.title, 'Ambitious target for 12 weeks');
      expect(w.body, contains('1:40:00'));
      expect(w.body, contains('about 2.0'));
      // A 7-point gap is more than one 20-week block away.
      expect(w.body, contains('more than one training block'));
      expect(w.body, contains('Aim for about'));
      expect(w.recommendedWeeks, lessThanOrEqualTo(20));
    });

    test('a longer plan can make the same target reasonable', () {
      final target = 108 * 60; // 1:48:00
      expect(warn(target: target, weeks: 6), isNotNull);
      expect(warn(target: target, weeks: 20), isNull);
    });

    test('no target, a slower target or placeholder fitness: no warning', () {
      expect(warn(target: null), isNull);
      expect(warn(target: 125 * 60), isNull);
      expect(warn(target: 100 * 60, provisional: true), isNull);
    });

    test('recommended weeks make the target reach the ceiling', () {
      final w = warn(target: 108 * 60, weeks: 6)!;
      expect(warn(target: 108 * 60, weeks: w.recommendedWeeks), isNull);
    });
  });

  group('plan-start page', () {
    final today = DateTime(2026, 10, 19);

    Future<void> pump(WidgetTester tester, OPagePlanStart page) async {
      await tester.binding.setSurfaceSize(const Size(400, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
    }

    OPagePlanStart introPage(int? selectedWeeks) => OPagePlanStart(
      options: [
        for (final w in OpenGoal.intro.planWeeks)
          PlanStartOption(startDate: today, weeks: w, isToday: true),
      ],
      selectedStart: selectedWeeks == null ? null : today,
      selectedWeeks: selectedWeeks,
      onSelect: (_) {},
      runway: PlanRunway.resolve(goal: 'intro', weeksAvailable: 10),
      goal: 'intro',
    );

    testWidgets('intro: the 6-week option shows the warning, 10 does not', (
      tester,
    ) async {
      await pump(tester, introPage(6));
      expect(find.text('Short walk/run plan'), findsOneWidget);

      await pump(tester, introPage(10));
      expect(find.text('Short walk/run plan'), findsNothing);

      await pump(tester, introPage(null));
      expect(find.byIcon(PhosphorIconsRegular.warning), findsNothing);
    });

    testWidgets('racer: a short runway and an extra warning both render', (
      tester,
    ) async {
      final runway = PlanRunway.resolve(goal: 'marathon', weeksAvailable: 9);
      await pump(
        tester,
        OPagePlanStart(
          options: [PlanStartOption(startDate: today, weeks: 9, isToday: true)],
          selectedStart: null,
          onSelect: (_) {},
          runway: runway,
          goal: 'marathon',
          extraWarnings: const [
            PlanLengthWarning(
              kind: PlanLengthWarningKind.ambitiousTarget,
              title: 'Ambitious target for 9 weeks',
              body: 'body',
              recommendedWeeks: 14,
            ),
          ],
        ),
      );
      expect(find.text('Short build for a marathon'), findsOneWidget);
      expect(find.text('Ambitious target for 9 weeks'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
