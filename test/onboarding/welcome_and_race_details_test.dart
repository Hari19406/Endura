import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

Future<void> _pumpAt(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_wrap(child));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  group('OPageRaceDetails', () {
    final today = DateTime(2026, 10, 18);

    OPageRaceDetails page({
      String? distance,
      DateTime? date,
      String? name,
      String? notice,
      ValueChanged<String>? onDistance,
    }) => OPageRaceDetails(
      distance: distance,
      raceDate: date,
      raceName: name,
      dateNotice: notice,
      today: today,
      onDistance: onDistance ?? (_) {},
      onDate: (_) {},
      onName: (_) {},
    );

    testWidgets('renders without overflow on a narrow phone', (tester) async {
      await _pumpAt(
        tester,
        const Size(340, 1600),
        page(distance: 'half_marathon', date: DateTime(2027, 2, 14)),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Tell us about\nyour race'), findsOneWidget);
    });

    testWidgets('no distance yet: the date field asks for one first', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(390, 1600), page());
      expect(find.text('Pick a distance first'), findsOneWidget);
      expect(find.byType(DatePickerDialog), findsNothing);
      await tester.tap(find.text('Pick a distance first'));
      await tester.pump();
      expect(find.byType(DatePickerDialog), findsNothing);
    });

    testWidgets('distance chips report their key', (tester) async {
      final picked = <String>[];
      await _pumpAt(
        tester,
        const Size(390, 1600),
        page(onDistance: picked.add),
      );
      for (final chip in const ['5K', '10K', 'Half', 'Marathon']) {
        await tester.tap(find.text(chip));
      }
      expect(picked, ['5k', '10k', 'half_marathon', 'marathon']);
    });

    testWidgets('distance picked, no date: the window and best-guess hint', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(390, 1600), page(distance: 'marathon'));
      // Marathon: 8 weeks (13 Dec) to 20 weeks (7 Mar).
      expect(
        find.textContaining('From Sun 13 Dec 2026 to Sun 7 Mar 2027'),
        findsOneWidget,
      );
      expect(find.textContaining('best guess'), findsOneWidget);
    });

    testWidgets('date picked: weeks away, plan length and the default name', (
      tester,
    ) async {
      await _pumpAt(
        tester,
        const Size(390, 1600),
        page(distance: 'half_marathon', date: DateTime(2027, 2, 14)),
      );
      expect(find.text('Sun 14 Feb 2027'), findsOneWidget);
      expect(
        find.text(
          "17 weeks away. We'll build a 17-week plan to get you there.",
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Leave it blank and we\'ll call it "February Half Marathon".',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a cleared date shows the reason instead of the summary', (
      tester,
    ) async {
      await _pumpAt(
        tester,
        const Size(390, 1600),
        page(
          distance: 'marathon',
          notice:
              'A marathon needs at least 8 weeks of training. Pick a later '
              'date.',
        ),
      );
      expect(find.textContaining('needs at least 8 weeks'), findsOneWidget);
      expect(find.textContaining('best guess'), findsNothing);
    });

    testWidgets('the 20-week limit is explained', (tester) async {
      await _pumpAt(tester, const Size(390, 1600), page());
      expect(find.textContaining('more than 20 weeks'), findsOneWidget);
    });
  });

  group('OPageWelcome — no overflow, clean hierarchy', () {
    Widget welcome() => OPageWelcome(
      firstName: 'Runner',
      goal: 'half_marathon',
      vdot: 44,
      planWeeks: 14,
      experienceLevel: 'intermediate',
      currentTimeSec: 118 * 60, // 1:58:00
      paceDistanceKm: 21.0975,
      runsPerWeek: 4,
      baselineWeeklyKm: 30,
      raceDate: DateTime.now().add(const Duration(days: 14 * 7)),
      onContinue: () {},
    );

    testWidgets('renders without overflow on a narrow phone', (tester) async {
      await _pumpAt(tester, const Size(340, 2400), welcome());
      expect(tester.takeException(), isNull);
      expect(find.text('PROJECTED FINISH'), findsOneWidget);
    });

    testWidgets('renders without overflow on a large phone', (tester) async {
      await _pumpAt(tester, const Size(480, 2400), welcome());
      expect(tester.takeException(), isNull);
    });

    testWidgets('hero shows the plan-details chip row', (tester) async {
      await _pumpAt(tester, const Size(390, 2200), welcome());
      expect(find.text('14 weeks'), findsOneWidget);
      expect(find.text('4 runs/week'), findsOneWidget);
      expect(find.textContaining('km/wk'), findsOneWidget);
      // the overwhelming 4-row matrix is gone
      expect(find.text('ALSO WITHIN REACH'), findsOneWidget);
      expect(find.text('Current'), findsNothing);
    });
  });
}
