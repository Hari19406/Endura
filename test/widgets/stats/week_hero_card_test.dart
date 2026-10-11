/// WeekHeroCard: hero distance + units, change vs previous week, tappable
/// day columns, week navigation and its touch targets.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/widgets/stats/week_hero_card.dart';
import 'package:run_app/widgets/week_nav_arrow.dart';

final _monday = DateTime(2026, 10, 5);

Future<void> _pump(
  WidgetTester t, {
  List<double> dayKm = const [6.2, 0, 8.0, 5.1, 0, 0, 14.1],
  double? previousKm = 28.3,
  bool isCurrentWeek = true,
  bool useMiles = false,
  VoidCallback? onPrev,
  VoidCallback? onNext,
  VoidCallback? onCurrent,
  double width = 375,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 1200);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: const [AppColors.dark]),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: WeekHeroCard(
            weekStart: _monday,
            dayKm: dayKm,
            totalSeconds: 3 * 3600 + 2 * 60,
            runCount: dayKm.where((d) => d > 0).length,
            previousWeekKm: previousKm,
            isCurrentWeek: isCurrentWeek,
            todayIndex: 6,
            useMiles: useMiles,
            onPreviousWeek: onPrev ?? () {},
            onNextWeek: isCurrentWeek ? null : (onNext ?? () {}),
            onCurrentWeek: onCurrent ?? () {},
          ),
        ),
      ),
    ),
  );
}

String _text(WidgetTester t, String key) =>
    t.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  testWidgets('hero shows the week total, time and runs', (t) async {
    await _pump(t);
    expect(_text(t, 'week-hero-distance'), '33.4');
    expect(find.text('km'), findsOneWidget);
    expect(find.text('3h 02m'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('RUNS'), findsOneWidget);
    expect(find.text('THIS WEEK'), findsOneWidget);
    expect(find.text('5 – 11 Oct'), findsOneWidget);
  });

  testWidgets('change vs the previous week', (t) async {
    await _pump(t);
    expect(find.text('18% vs previous week (28.3 km)'), findsOneWidget);
    expect(find.text('▲'), findsOneWidget);
  });

  testWidgets('miles: hero, comparison and day caption convert', (t) async {
    await _pump(t, useMiles: true);
    expect(_text(t, 'week-hero-distance'), '20.8');
    expect(find.text('mi'), findsOneWidget);
    expect(find.textContaining('(17.6 mi)'), findsOneWidget);
    expect(_text(t, 'week-hero-day-caption'), 'Longest: Sun · 8.8 mi');
  });

  testWidgets('no previous week to compare: no delta', (t) async {
    await _pump(t, previousKm: 0);
    expect(find.byKey(const Key('week-hero-delta')), findsNothing);
  });

  testWidgets('an empty current week says so', (t) async {
    await _pump(t, dayKm: const [0, 0, 0, 0, 0, 0, 0]);
    expect(_text(t, 'week-hero-distance'), '0.0');
    expect(find.text('No runs this week yet.'), findsOneWidget);
  });

  testWidgets('tapping a day shows its distance; tapping again clears', (
    t,
  ) async {
    await _pump(t);
    expect(_text(t, 'week-hero-day-caption'), 'Longest: Sun · 14.1 km');
    await t.tap(find.byKey(const Key('week-hero-day-2')));
    await t.pump();
    expect(_text(t, 'week-hero-day-caption'), 'Wed 7 Oct · 8.0 km');
    await t.tap(find.byKey(const Key('week-hero-day-1')));
    await t.pump();
    expect(_text(t, 'week-hero-day-caption'), 'Tue 6 Oct · No run');
    await t.tap(find.byKey(const Key('week-hero-day-1')));
    await t.pump();
    expect(_text(t, 'week-hero-day-caption'), 'Longest: Sun · 14.1 km');
  });

  testWidgets('every day column is a full-height tap target', (t) async {
    await _pump(t, width: 320);
    for (var i = 0; i < 7; i++) {
      final size = t.getSize(find.byKey(Key('week-hero-day-$i')));
      expect(size.height, greaterThanOrEqualTo(48), reason: 'day $i');
      expect(size.width, greaterThanOrEqualTo(30), reason: 'day $i');
    }
  });

  testWidgets('arrows are 48dp and wired; next disabled on this week', (
    t,
  ) async {
    var prev = 0;
    await _pump(t, onPrev: () => prev++);
    for (final e in find.byType(WeekNavArrow).evaluate()) {
      final size = (e.renderObject! as RenderBox).size;
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    await t.tap(find.byTooltip('Previous week'));
    expect(prev, 1);
    final next = t.widget<IconButton>(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is WeekNavArrow && w.forward),
        matching: find.byType(IconButton),
      ),
    );
    expect(next.onPressed, isNull);
    expect(find.byKey(const Key('week-hero-back-to-current')), findsNothing);
  });

  testWidgets('a past week offers next and "Back to this week"', (t) async {
    var next = 0, current = 0;
    await _pump(
      t,
      isCurrentWeek: false,
      onNext: () => next++,
      onCurrent: () => current++,
    );
    expect(find.text('WEEK'), findsOneWidget);
    await t.tap(find.byTooltip('Next week'));
    await t.tap(find.byKey(const Key('week-hero-back-to-current')));
    await t.tap(find.byKey(const Key('week-hero-range')));
    expect(next, 1);
    expect(current, 2);
  });
}
