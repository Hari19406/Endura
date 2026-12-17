// Home's ring + streak tiles: square at normal text, no overflow at 2x.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/week_progress_tiles.dart';

Widget _host(Widget child, {double scale = 1}) => MaterialApp(
  theme: AppTheme.dark,
  builder: (context, w) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: w!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: child,
    ),
  ),
);

void _size(WidgetTester t, double width) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 900);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('two equal squares with the week and the streak', (t) async {
    // The test font is far wider than the app's, so give it a wide screen.
    _size(t, 500);
    var taps = 0;
    await t.pumpWidget(
      _host(
        WeekProgressTiles(
          done: 2,
          target: 3,
          hasOpenRuns: true,
          streakWeeks: 4,
          onRingTap: () => taps++,
        ),
      ),
    );
    final ring = t.getSize(find.byKey(const Key('week-ring-tile')));
    final streak = t.getSize(find.byKey(const Key('week-streak-tile')));
    expect(ring, streak);
    expect(ring.height, moreOrLessEquals(ring.width, epsilon: 0.5));
    expect(find.text('1 more to go'), findsOneWidget);
    expect(find.text('good weeks in a row'), findsOneWidget);
    await t.tap(find.byKey(const Key('week-ring-tile')));
    expect(taps, 1);
  });

  testWidgets('captions for a finished, closed, empty and new week', (t) async {
    _size(t, 393);
    Future<void> pump(int done, int target, bool open) => t.pumpWidget(
      _host(
        WeekProgressTiles(
          done: done,
          target: target,
          hasOpenRuns: open,
          streakWeeks: 0,
        ),
      ),
    );
    await pump(3, 3, false);
    expect(find.text('Week complete'), findsOneWidget);
    await pump(1, 3, false);
    expect(find.text('1 of 3 done'), findsOneWidget);
    await pump(0, 0, false);
    expect(find.text('No runs this week'), findsOneWidget);
    expect(find.text('Finish this week'), findsOneWidget);
  });

  testWidgets('the streak tile says when a week was forgiven or lost', (
    t,
  ) async {
    _size(t, 393);
    Future<void> pump(int streak, {bool forgiven = false}) => t.pumpWidget(
      _host(
        WeekProgressTiles(
          done: 0,
          target: 3,
          hasOpenRuns: true,
          streakWeeks: streak,
          lastWeekForgiven: forgiven,
          hadStreak: true,
        ),
      ),
    );
    await pump(8, forgiven: true);
    expect(find.text('Last week forgiven'), findsOneWidget);
    await pump(9);
    expect(find.text('good weeks in a row'), findsOneWidget);
    await pump(0);
    expect(find.text('Start a new one this week'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final w in [320.0, 375.0]) {
    testWidgets('${w.toInt()}dp 2x: nothing overflows', (t) async {
      _size(t, w);
      await t.pumpWidget(
        _host(
          const WeekProgressTiles(
            done: 6,
            target: 7,
            hasOpenRuns: true,
            streakWeeks: 0,
          ),
          scale: 2,
        ),
      );
      expect(t.takeException(), isNull);
    });
  }
}
