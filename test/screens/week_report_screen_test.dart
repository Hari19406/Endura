/// The earned-week screen and Home's card for it: what each kind of week shows,
/// that it fits large text, and that Done closes it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/week_report_screen.dart';
import 'package:run_app/services/week_report_service.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/week_report_card.dart';

WeekReport _report(WeekOutcome outcome) => WeekReport(
  weekMonday: DateTime(2026, 12, 14),
  weekOver: false,
  outcome: outcome,
  ringDone: outcome == WeekOutcome.earned ? 4 : 2,
  ringGoal: outcome == WeekOutcome.earned ? 4 : 3,
  planComplete: outcome == WeekOutcome.earned,
  streakWeeks: outcome == WeekOutcome.earned ? 6 : 5,
  runDays: 4,
  weeklyTarget: 4,
  runCount: 4,
  distanceKm: 26,
  movingSeconds: 9660,
  highlight: outcome == WeekOutcome.other
      ? const WeekHighlight(HighlightKind.total, runs: 23, km: 142)
      : const WeekHighlight(HighlightKind.longestRun, km: 14),
  shelf: [
    for (var i = 5; i >= 0; i--)
      ShelfWeek(
        DateTime(2026, 12, 14 - 7 * i),
        i == 0
            ? (outcome == WeekOutcome.earned ? ShelfState.won : ShelfState.open)
            : i == 2
            ? ShelfState.forgiven
            : ShelfState.won,
      ),
  ],
  next: const NextWeek(runs: 4, km: 29, longKm: 14),
);

Widget _app(Widget child, {double textScale = 1, bool still = true}) =>
    MaterialApp(
      theme: AppTheme.dark,
      builder: (context, navigator) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: still,
        ),
        child: navigator!,
      ),
      home: child,
    );

void main() {
  testWidgets('an earned week shows the ribbon, medal and next week', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(WeekReportScreen(report: _report(WeekOutcome.earned))),
    );
    expect(find.text('WEEK COMPLETE'), findsOneWidget);
    expect(find.text('You earned this week.'), findsOneWidget);
    expect(find.text('weeks in a row'), findsOneWidget);
    expect(find.byKey(const Key('week-report-ribbon')), findsOneWidget);
    expect(find.byKey(const Key('week-report-best')), findsOneWidget);
    expect(find.text('2h 41m'), findsOneWidget);
    expect(
      find.text('Next week: 4 runs, 29 km, long run 14 km'),
      findsOneWidget,
    );
  });

  testWidgets('a week short of it gets an open ring and no ribbon', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(WeekReportScreen(report: _report(WeekOutcome.oneLeft))),
    );
    expect(find.text('One run left.'), findsOneWidget);
    expect(find.text('2/3'), findsOneWidget);
    expect(find.byKey(const Key('week-report-ribbon')), findsNothing);
  });

  testWidgets('the running total is not dressed up as a best', (tester) async {
    await tester.pumpWidget(
      _app(WeekReportScreen(report: _report(WeekOutcome.other))),
    );
    expect(find.text('23 runs and 142.0 km with us so far'), findsOneWidget);
    expect(find.byKey(const Key('week-report-best')), findsNothing);
  });

  testWidgets('fits a small phone at 200% text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final outcome in WeekOutcome.values) {
      await tester.pumpWidget(
        _app(
          WeekReportScreen(key: ValueKey(outcome), report: _report(outcome)),
          textScale: 2,
        ),
      );
      expect(tester.takeException(), isNull, reason: '$outcome');
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: WeekReportCard(report: _report(outcome), onTap: () {}),
          ),
          textScale: 2,
        ),
      );
      expect(tester.takeException(), isNull, reason: 'card $outcome');
    }
  });

  testWidgets('animates in, then Done closes it', (tester) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: WeekReportCard(
              report: _report(WeekOutcome.earned),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      WeekReportScreen(report: _report(WeekOutcome.earned)),
                ),
              ),
            ),
          ),
        ),
        still: false,
      ),
    );
    await tester.tap(find.text('You earned this week'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('week-report-done')));
    await tester.pumpAndSettle();
    expect(find.byType(WeekReportScreen), findsNothing);
  });
}
