/// ConsistencyCard: streak headline copy, heatmap day taps → read-only
/// detail row, totals, and the no-runs state.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/consistency_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/activity_heatmap.dart';
import 'package:run_app/widgets/stats/consistency_card.dart';

final _now = DateTime(2026, 11, 4, 12); // Wednesday

/// Three full weeks (4 run days each) before this one, then Mon + Tue.
List<HeatmapRun> _streakRuns() {
  final dates = <DateTime>[
    for (var back = 3; back >= 1; back--)
      for (final d in const [0, 1, 3, 6])
        DateTime(2026, 11, 2 - 7 * back + d, 7),
    DateTime(2026, 11, 2, 7),
    DateTime(2026, 11, 3, 7),
  ];
  return [
    for (var i = 0; i < dates.length; i++)
      HeatmapRun(date: dates[i], km: 5.0 + i % 3),
  ];
}

Future<void> _pump(
  WidgetTester t,
  List<HeatmapRun> runs, {
  ValueChanged<bool>? onTapped,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(375, 1200);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        extensions: const [AppColors.dark],
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConsistencyCard(
            data: ActivityHeatmapData.build(
              runs: runs,
              now: _now,
              weeklyTarget: 4,
            ),
            useMiles: false,
            onDayTapped: onTapped,
          ),
        ),
      ),
    ),
  );
}

/// Taps the heatmap cell for [weekday] (0 = Mon) in the current week.
Future<void> _tapThisWeek(WidgetTester t, int weekday) async {
  final grid = t.getRect(find.byKey(const Key('consistency-heatmap')));
  // Last column: 3px pad + 52 × 16px pitch; rows start below the 17px
  // month-label band. Aim at the cell centre.
  await t.tapAt(
    Offset(grid.left + 3 + 52 * 16 + 6, grid.top + 17 + weekday * 16 + 6),
  );
  await t.pump();
}

String _detail(WidgetTester t) => t
    .widget<Text>(find.byKey(const Key('consistency-day-detail')))
    .textSpan!
    .toPlainText();

void main() {
  group('streakCopy', () {
    ConsistencyData data({
      int cur = 0,
      int best = 0,
      int thisWeek = 0,
      int target = 4,
    }) => ConsistencyData(
      currentStreak: cur,
      longestStreak: best,
      runsThisWeek: thisWeek,
      weeklyTarget: target,
      targetHitThisWeek: thisWeek >= target,
    );

    test('alive streak with runs still needed', () {
      final c = streakCopy(
        data(cur: 6, best: 11, thisWeek: 2),
        now: _now,
        ranToday: false,
      );
      expect(c.title, '6-week streak');
      expect(c.subtitle, '2 of 4 this week · 2 more by Sunday keeps it going');
    });

    test('ended streak invites a new one', () {
      final c = streakCopy(
        data(best: 11, thisWeek: 2),
        now: _now,
        ranToday: false,
      );
      expect(c.title, 'Streak ended');
      expect(c.subtitle, endsWith('starts a new one'));
    });

    test('target already hit', () {
      final c = streakCopy(
        data(cur: 3, best: 3, thisWeek: 4),
        now: _now,
        ranToday: true,
      );
      expect(c.subtitle, "This week's target hit");
    });

    test('no promise when too few days are left', () {
      // Saturday, ran today, 1 of 4 → 3 needed, 1 day (Sunday) left.
      final c = streakCopy(
        data(cur: 2, best: 2, thisWeek: 1),
        now: DateTime(2026, 11, 7, 9),
        ranToday: true,
      );
      expect(c.subtitle, '1 of 4 this week');
    });

    test('brand-new runner', () {
      final c = streakCopy(data(), now: _now, ranToday: false);
      expect(c.title, 'No streak yet');
      expect(c.subtitle, 'Run 4 times in a week to start one');
      expect(
        streakCopy(data(target: 1), now: _now, ranToday: false).subtitle,
        'Run once in a week to start one',
      );
    });
  });

  testWidgets('shows the streak, best and 12-month totals', (t) async {
    await _pump(t, _streakRuns());
    expect(find.text('3-week streak'), findsOneWidget);
    expect(find.text('3 wk'), findsOneWidget);
    expect(find.text('BEST'), findsOneWidget);
    final totals = t
        .widget<Text>(find.byKey(const Key('consistency-totals')))
        .textSpan!
        .toPlainText();
    expect(totals, startsWith('14 active days · '));
    // Opens on the most recent run day.
    expect(_detail(t), startsWith('Tue 3 Nov'));
  });

  testWidgets('tapping a day shows it; nothing opens', (t) async {
    final tapped = <bool>[];
    await _pump(t, _streakRuns(), onTapped: tapped.add);

    await _tapThisWeek(t, 0); // Monday
    expect(_detail(t), startsWith('Mon 2 Nov'));
    expect(_detail(t), contains('1 run'));
    expect(tapped, [true]);
    expect(find.text('Open'), findsNothing);

    await _tapThisWeek(t, 2); // today, no run yet
    expect(_detail(t), contains('Rest day'));
    expect(tapped, [true, false]);

    await _tapThisWeek(t, 4); // Friday — future, ignored
    expect(_detail(t), contains('Wed 4 Nov'));
    expect(tapped, hasLength(2));
  });

  testWidgets('no runs: empty state, no totals', (t) async {
    await _pump(t, const []);
    expect(find.text('No streak yet'), findsOneWidget);
    expect(find.text('Your first run lights this up.'), findsOneWidget);
    expect(find.byKey(const Key('consistency-totals')), findsNothing);
    expect(find.text('BEST'), findsNothing);
  });
}
