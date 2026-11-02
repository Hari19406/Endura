import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/models/run_source.dart';
import 'package:run_app/screens/history_tab.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:run_app/widgets/route_map_preview.dart';

RunRecord _run({
  required int id,
  required double km,
  required DateTime date,
  required String type,
  int? rpe,
  double elevation = 0,
  String polyline = '',
}) => RunRecord(
  id: id,
  distanceKm: km,
  averagePace: '5:00',
  durationSeconds: (km * 300).round(),
  date: date,
  routePolyline: polyline,
  workoutType: type,
  rpe: rpe,
  elevationGain: elevation,
);

/// Ordered `date DESC`, matching what `getAllRuns()` hands the tab.
final _records = <RunRecord>[
  _run(id: 1, km: 10, date: DateTime(2026, 9, 1), type: 'easy'),
  _run(
    id: 2,
    km: 8,
    date: DateTime(2026, 8, 20),
    type: 'tempo',
    rpe: 7,
    elevation: 120,
    polyline: '12.97,77.59;12.98,77.60;12.99,77.61',
  ),
  _run(id: 3, km: 20, date: DateTime(2026, 8, 10), type: 'long'),
  _run(id: 4, km: 6, date: DateTime(2026, 7, 15), type: 'tempo'),
];

Future<void> _pump(
  WidgetTester tester, {
  List<RunRecord>? records,
  void Function(RunRecord)? onOpenRun,
  String? athleteName = 'Hari Haran',
  String? avatarUrl,
}) async {
  // The tab is a lazy CustomScrollView: on the default 800x600 test surface
  // anything below the fold is never built, so give it a tall viewport and
  // assert against the whole list rather than scrolling between every check.
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: HistoryTab(
          records: records ?? _records,
          onRefresh: () async {},
          onOpenRun: onOpenRun ?? (_) {},
          athleteName: athleteName,
          avatarUrl: avatarUrl,
          placeLookup: (_, _) async => 'Adyar, Tamil Nadu',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  // Totals and trends belong to the Stats tab; History is just the runs.
  group('HistoryTab has no summary card', () {
    testWidgets('no lifetime totals or monthly chart', (tester) async {
      await _pump(tester);

      expect(find.text('LIFETIME'), findsNothing);
      expect(find.text('LAST 12 MONTHS'), findsNothing);
      expect(find.text('44.0'), findsNothing);
      expect(find.byKey(const Key('history-monthly-bars')), findsNothing);
    });
  });

  group('HistoryTab list and filtering', () {
    testWidgets('one card per run, no month headers', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);

      expect(find.text('SEPTEMBER 2026'), findsNothing);
      expect(find.text('August 2026'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r' run, ')), findsNWidgets(4));
      semantics.dispose();
    });

    testWidgets('filtering drops non-matching runs', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);

      await tester.tap(find.text('Tempo'));
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel(RegExp(r'^Tempo run')), findsNWidgets(2));
      expect(find.bySemanticsLabel(RegExp(r'^Easy Run')), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'^Long Run')), findsNothing);
      semantics.dispose();
    });

    testWidgets('card shows labelled stats', (tester) async {
      await _pump(tester);

      // Run 2: 8 km tempo, 2400 s, 120 m. Elevation stays off the card
      // for now (lifetime elevation is still in the summary).
      expect(find.text('8.00 km'), findsOneWidget);
      expect(find.text('5:00/km'), findsWidgets);
      expect(find.text('40:00'), findsOneWidget);
      expect(find.text('120 m'), findsNothing);
      expect(find.text('Elev gain'), findsNothing);
      expect(find.text('RPE 7/10'), findsOneWidget);
    });

    testWidgets('athlete header replaces the run-type line', (tester) async {
      await _pump(tester);

      expect(find.text('Hari Haran'), findsNWidgets(4));
      expect(find.text('HH'), findsNWidgets(4)); // no avatar → initials
      // Run type is no longer printed on the card (chips still filter by it).
      expect(find.text('Tempo Run'), findsNWidgets(2)); // default titles
      expect(find.text('Tempo'), findsOneWidget); // the filter chip only
    });

    testWidgets('place line shows only for runs with a route', (tester) async {
      await _pump(tester);

      // Only run 2 has a polyline.
      expect(find.byKey(const Key('history-run-place')), findsOneWidget);
      expect(find.text('Adyar, Tamil Nadu'), findsOneWidget);
    });

    testWidgets('only runs with a route get the map', (tester) async {
      await _pump(tester);

      // Only run 2 has a polyline; no MapTiler key in tests, so the map
      // shows its trace fallback rather than requesting tiles.
      expect(find.byType(RouteMapPreview), findsOneWidget);
    });

    testWidgets('offers a way out of an empty filtered state', (tester) async {
      await _pump(
        tester,
        records: [
          _run(id: 1, km: 10, date: DateTime(2026, 9, 1), type: 'easy'),
        ],
      );

      await tester.tap(find.text('Intervals'));
      await tester.pumpAndSettle();

      expect(find.text('No intervals yet'), findsOneWidget);
      expect(find.text('Clear filter'), findsOneWidget);

      await tester.tap(find.text('Clear filter'));
      await tester.pumpAndSettle();

      expect(find.text('No intervals yet'), findsNothing);
      expect(find.text('Easy Run'), findsOneWidget);
    });
  });

  group('HistoryTab card routing', () {
    // Guards the regression the old implementation was open to: the History
    // tab used to pair `_runRecords[i]` with `_runHistory[i]` positionally,
    // which silently mismatched once the list was grouped or filtered.
    testWidgets('opens the run whose card was tapped, while filtered', (
      tester,
    ) async {
      RunRecord? opened;
      await _pump(tester, onOpenRun: (r) => opened = r);

      await tester.tap(find.text('Tempo'));
      await tester.pumpAndSettle();

      // Second tempo card in the filtered list — id 4, not id 2.
      await tester.tap(find.text('6.00 km'));
      await tester.pumpAndSettle();

      expect(opened, isNotNull);
      expect(opened!.id, 4);
      expect(opened!.workoutType, 'tempo');
      expect(opened!.date, DateTime(2026, 7, 15));
    });

    testWidgets('opens the correct run from an unfiltered list', (
      tester,
    ) async {
      RunRecord? opened;
      await _pump(tester, onOpenRun: (r) => opened = r);

      await tester.tap(find.text('20.00 km'));
      await tester.pumpAndSettle();

      expect(opened?.id, 3);
      expect(opened?.workoutType, 'long');
    });
  });

  group('HistoryTab layout robustness', () {
    // The hero number, month header and card distance all sit in unflexed
    // Rows; at a large system text scale they overflowed the card before
    // maxLines/ellipsis + Flexible were added.
    testWidgets('does not overflow at a large text scale on a narrow phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: HistoryTab(
                records: _records,
                onRefresh: () async {},
                onOpenRun: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('HistoryTab empty history', () {
    testWidgets('shows the no-runs state and no filter chrome', (tester) async {
      await _pump(tester, records: const []);

      expect(find.text('No runs yet'), findsOneWidget);
      expect(find.text('Your first run will show here'), findsOneWidget);
      expect(find.text('Tempo'), findsNothing);
    });
  });

  // The chip row used to be pinned, and slid under the You header's
  // translucent segmented tabs where it showed through. It now scrolls away
  // with the summary card.
  group('filter row', () {
    Future<void> pumpPhone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            backgroundColor: Colors.transparent,
            body: HistoryTab(
              records: [
                for (var i = 0; i < 30; i++)
                  _run(
                    id: i + 1,
                    km: 5 + i % 7,
                    date: DateTime(2026, 9, 28).subtract(Duration(days: i * 3)),
                    type: i.isEven ? 'easy' : 'tempo',
                  ),
              ],
              onRefresh: () async {},
              onOpenRun: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('scrolls away with the list instead of pinning', (
      tester,
    ) async {
      await pumpPhone(tester);
      final row = find.byKey(const Key('history-filter-row'));
      expect(row, findsOneWidget);
      final restingTop = tester.getTopLeft(row).dy;
      expect(restingTop, greaterThan(0));

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      // Gone (scrolled off and recycled) or above the viewport — never
      // stuck at the top.
      if (row.evaluate().isNotEmpty) {
        expect(tester.getBottomLeft(row).dy, lessThanOrEqualTo(0));
      }
    });

    testWidgets('chips filter the list', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPhone(tester);
      expect(find.bySemanticsLabel(RegExp(r'^Easy Run')), findsWidgets);

      await tester.tap(find.text('Tempo'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(r'^Easy Run')), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'^Tempo run')), findsWidgets);
      semantics.dispose();
    });
  });

  group('formatHistoryWhen', () {
    final now = DateTime(2026, 11, 2, 9, 0);

    test('uses calendar days, not 24-hour spans', () {
      // 10 hours ago, but on the previous calendar day.
      expect(
        formatHistoryWhen(DateTime(2026, 11, 1, 23, 0), now),
        'Yesterday at 11:00 PM',
      );
      expect(
        formatHistoryWhen(DateTime(2026, 11, 2, 6, 12), now),
        'Today at 6:12 AM',
      );
    });

    test('older runs this year show weekday and date', () {
      expect(
        formatHistoryWhen(DateTime(2026, 10, 27, 6, 20), now),
        'Tue 27 Oct at 6:20 AM',
      );
    });

    test('runs from an earlier year show the year', () {
      expect(
        formatHistoryWhen(DateTime(2025, 12, 30, 7, 0), now),
        '30 Dec 2025 at 7:00 AM',
      );
    });
  });

  group('HistoryTab imported runs', () {
    testWidgets('only watch imports get the watch cue, labelled by app', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        records: [
          RunRecord(
            id: 9,
            distanceKm: 5,
            averagePace: '5:00',
            durationSeconds: 1500,
            date: DateTime(2026, 10, 18),
            routePolyline: '',
            source: RunSource.healthConnect,
            sourceApp: 'Garmin Connect',
            externalId: 'hc-9',
          ),
          _records.first,
        ],
      );

      expect(find.byIcon(PhosphorIconsRegular.watch), findsOneWidget);
      // Merged into the card's button node, so check the annotation itself.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == 'Recorded with Garmin Connect',
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });
  });
}
