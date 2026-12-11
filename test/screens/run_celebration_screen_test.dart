/// Run-finish celebration: the ribbon intro with km markers, copy that fits
/// the run, the week row, the new-best badge, waiting for a tap, and reduce
/// motion.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/run_celebration_screen.dart';
import 'package:run_app/services/best_efforts_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _week = [
  CelebrationDay.done,
  CelebrationDay.rest,
  CelebrationDay.done,
  CelebrationDay.rest,
  CelebrationDay.done,
  CelebrationDay.open,
  CelebrationDay.rest,
];

const _fiveKBest = RunBestEffort(
  category: DistanceCategory.k5,
  elapsedSeconds: 1450,
  rank: 1,
  totalEfforts: 6,
  bestSeconds: 1450,
);

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  theme: ThemeData(
    brightness: Brightness.dark,
    extensions: const [AppColors.dark],
  ),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(400, 860),
      disableAnimations: reduceMotion,
    ),
    child: child,
  ),
);

RunCelebrationScreen _screen({
  required VoidCallback onContinue,
  bool plan = false,
  String type = 'free',
  String pace = '5:17',
  String name = 'Hari',
  CelebrationExtras extras = CelebrationExtras.empty,
}) => RunCelebrationScreen(
  distanceKm: 8.04,
  durationSeconds: 2551,
  averagePace: pace,
  workoutType: type,
  isPlanWorkout: plan,
  weekNumber: plan ? 3 : null,
  todayWeekday: plan ? 4 : null,
  firstName: name,
  extras: Future.value(extras),
  onContinue: onContinue,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('counts the distance up and waits for a tap', (t) async {
    t.view.physicalSize = const Size(400, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var continued = 0;
    await t.pumpWidget(_host(_screen(onContinue: () => continued++)));
    await t.pump();

    // Mid-intro: number still counting, taps ignored.
    await t.pump(const Duration(milliseconds: 1500));
    await t.tap(find.byKey(const Key('celebration-tap')));
    expect(continued, 0);

    await t.pump(const Duration(milliseconds: 2800));
    expect(find.text('8.04'), findsOneWidget);
    expect(find.text('Nice run, Hari.'), findsOneWidget);
    expect(find.text('RUN SAVED'), findsOneWidget);
    expect(find.text('42:31'), findsOneWidget);
    expect(find.text('5:17 /km'), findsOneWidget);

    // Nothing moves on by itself.
    await t.pump(const Duration(seconds: 5));
    expect(continued, 0);

    await t.tap(find.byKey(const Key('celebration-tap')));
    expect(continued, 1);
    // Only once.
    await t.tap(find.byKey(const Key('celebration-tap')));
    expect(continued, 1);
  });

  testWidgets('plan workout: headline, week line and dots', (t) async {
    await t.pumpWidget(
      _host(
        _screen(
          onContinue: () {},
          plan: true,
          type: 'tempo',
          extras: const CelebrationExtras(week: _week),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 4300));

    expect(find.text('WORKOUT COMPLETE'), findsOneWidget);
    expect(find.text('Tempo done.'), findsOneWidget);
    expect(find.text('Week 3 · 3 of 4 runs this week'), findsOneWidget);
    expect(find.byKey(const Key('celebration-week')), findsOneWidget);
    // Three done days → three ticks (today's has flipped by now).
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(3));
    // No time/pace chips on a plan workout with a week row.
    expect(find.text('42:31'), findsNothing);
  });

  testWidgets('new best: headline and badge', (t) async {
    await t.pumpWidget(
      _host(
        _screen(
          onContinue: () {},
          extras: const CelebrationExtras(newBest: _fiveKBest),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 4300));

    expect(find.text('That was your fastest 5K.'), findsOneWidget);
    expect(find.text('★ New 5K best · 24:10'), findsOneWidget);
  });

  testWidgets('no name and no pace: plain copy, time chip only', (t) async {
    await t.pumpWidget(
      _host(_screen(onContinue: () {}, name: '', pace: '--:--')),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 4300));

    expect(find.text('Nice run.'), findsOneWidget);
    expect(find.text('42:31'), findsOneWidget);
    expect(find.textContaining('/km'), findsNothing);
  });

  testWidgets('reduce motion: everything shown at once, tap works', (t) async {
    var continued = 0;
    await t.pumpWidget(
      _host(_screen(onContinue: () => continued++), reduceMotion: true),
    );
    await t.pump();

    expect(find.text('8.04'), findsOneWidget);
    expect(find.text('Nice run, Hari.'), findsOneWidget);
    await t.tap(find.byKey(const Key('celebration-tap')));
    expect(continued, 1);
  });

  testWidgets('system back moves on to the summary', (t) async {
    var continued = 0;
    await t.pumpWidget(_host(_screen(onContinue: () => continued++)));
    await t.pump();
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    await nav.maybePop();
    await t.pump();
    expect(continued, 1);
  });

  group('ribbon', () {
    test('one marker per whole kilometre, in step with the count', () {
      final m = celebrationMarkerFractions(5.02, 0.97);
      expect(m.length, 5);
      // Marker i sits where the count reads i, on the 97% mark of the ribbon.
      expect(m.first, closeTo(1 / 5.02 * 0.97, 1e-9));
      expect(m.last, closeTo(5 / 5.02 * 0.97, 1e-9));
    });

    test('no markers under one kilometre, at most twelve on a long run', () {
      expect(celebrationMarkerFractions(0.8, 0.97), isEmpty);
      expect(
        celebrationMarkerFractions(42.2, 0.97).length,
        lessThanOrEqualTo(12),
      );
    });

    test('geometry runs from top right to bottom left', () {
      final g = RibbonGeometry.forSize(const Size(300, 650));
      final first = g.at(0).p, last = g.at(1).p;
      expect(first.dx, greaterThan(300));
      expect(first.dy, lessThan(650 * 0.2));
      expect(last.dx, lessThan(0));
      expect(last.dy, greaterThan(650 * 0.8));
      expect(g.upTo(0.5).last.u, 0.5);
    });
  });

  group('pickNewBest', () {
    RunBestEffort e(DistanceCategory c, {int rank = 1, int total = 3}) =>
        RunBestEffort(
          category: c,
          elapsedSeconds: 100,
          rank: rank,
          totalEfforts: total,
          bestSeconds: 100,
        );

    test('longest all-time best wins', () {
      expect(
        pickNewBest([e(DistanceCategory.k1), e(DistanceCategory.k5)])?.category,
        DistanceCategory.k5,
      );
    });

    test('ignores non-bests and first-ever efforts', () {
      expect(
        pickNewBest([
          e(DistanceCategory.k5, rank: 2),
          e(DistanceCategory.k10, total: 1),
        ]),
        isNull,
      );
    });
  });
}
