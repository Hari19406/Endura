/// The free-trial page must state the trial terms plainly, follow the picked
/// plan, and stay hidden until launch.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/free_trial_page.dart';

const _yearly = TrialPlanOption(
  label: 'Yearly',
  price: '₹3,650',
  period: 'year',
  perMonth: '₹304/mo',
  fullPrice: '₹5,988',
  badge: 'SAVE 39%',
  trialDays: 7,
);
const _monthly = TrialPlanOption(
  label: 'Monthly',
  price: '₹499',
  period: 'month',
  trialDays: 7,
);

Widget _host({
  List<TrialPlanOption> options = const [_yearly, _monthly],
  List<double> weeklyKm = const [20, 30, 40, 55, 30],
  bool loading = false,
  Future<void> Function(TrialPlanOption)? onStart,
  VoidCallback? onRetry,
}) => MaterialApp(
  home: FreeTrialPage(
    title: '18 weeks to the March Half Marathon',
    summary: '4 runs a week · peaks at 55 km',
    weeklyKm: weeklyKm,
    options: options,
    loading: loading,
    onStart: onStart ?? (_) async {},
    onRetry: onRetry,
  ),
);

double _peakLabelOpacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.ancestor(
        of: find.text('55 km'),
        matching: find.byType(AnimatedOpacity),
      ),
    )
    .opacity;

void main() {
  test('hidden until the trial launches', () {
    expect(kFreeTrialPageEnabled, isFalse);
  });

  test('dismiss label stays word for word', () {
    expect(kTrialDismissLabel, "No thanks, I don't want to finish strong");
  });

  testWidgets('yearly is selected by default with its terms', (tester) async {
    await tester.pumpWidget(_host());

    expect(find.text('SAVE 39%'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Your whole plan unlocks'), findsOneWidget);
    expect(find.text('Day 5'), findsOneWidget);
    expect(find.textContaining('no charge'), findsOneWidget);
    expect(find.text('Day 7'), findsOneWidget);
    expect(find.text('Yearly plan starts, ₹3,650'), findsOneWidget);
    expect(
      find.text('7 days free, then ₹3,650/year. Cancel anytime.'),
      findsOneWidget,
    );
    expect(find.text(kTrialDismissLabel), findsOneWidget);
  });

  testWidgets('picking monthly updates the terms and is what starts', (
    tester,
  ) async {
    TrialPlanOption? started;
    await tester.pumpWidget(_host(onStart: (o) async => started = o));

    await tester.ensureVisible(find.text('Monthly'));
    await tester.tap(find.text('Monthly'));
    await tester.pump();
    expect(find.text('Monthly plan starts, ₹499'), findsOneWidget);
    expect(
      find.text('7 days free, then ₹499/month. Cancel anytime.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Start 7-day free trial'));
    await tester.pump();
    expect(started, same(_monthly));
  });

  testWidgets('a plan with no trial drops the rail and the trial wording', (
    tester,
  ) async {
    const noTrial = TrialPlanOption(
      label: 'Yearly',
      price: '₹3,650',
      period: 'year',
    );
    await tester.pumpWidget(_host(options: const [noTrial]));

    expect(find.text('Today'), findsNothing);
    expect(find.text('Pick a plan'), findsOneWidget);
    expect(find.text('Continue with yearly'), findsOneWidget);
    expect(find.text('₹3,650/year. Cancel anytime.'), findsOneWidget);
  });

  testWidgets('the course names its peak week and both ends', (tester) async {
    await tester.pumpWidget(_host());
    // Runs the draw-on to the end, through the finish marker.
    await tester.pumpAndSettle();

    expect(find.text('Week 1'), findsOneWidget);
    expect(find.text('Week 4'), findsOneWidget); // peak
    expect(find.text('55 km'), findsOneWidget);
    expect(find.text('Week 5'), findsOneWidget);
  });

  testWidgets('reduce motion: the course is already drawn', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _host(),
      ),
    );

    expect(_peakLabelOpacity(tester), 1);
  });

  testWidgets('otherwise the peak appears as the line reaches it', (
    tester,
  ) async {
    await tester.pumpWidget(_host());
    expect(_peakLabelOpacity(tester), 0);

    await tester.pumpAndSettle();
    expect(_peakLabelOpacity(tester), 1);
  });

  testWidgets('the sheet rests below the top third and pulls up over it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host());
    await tester.pump();

    final sheet = find.byKey(const Key('free-trial-sheet'));
    final resting = tester.getTopLeft(sheet).dy;
    expect(resting, moreOrLessEquals(800 / 3, epsilon: 1));

    await tester.drag(
      find.text('18 weeks to the March Half Marathon'),
      const Offset(0, -150),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(sheet).dy, lessThan(resting - 100));

    // The CTA stays pinned wherever the sheet is.
    expect(find.text('Start 7-day free trial').hitTestable(), findsOneWidget);
  });

  testWidgets('no usable weekly distances: the course is left out', (
    tester,
  ) async {
    for (final weeklyKm in const [
      <double>[],
      <double>[0, 0],
    ]) {
      await tester.pumpWidget(_host(weeklyKm: weeklyKm));
      expect(find.text('Week 1'), findsNothing);
    }
  });

  testWidgets('a one-week plan still draws', (tester) async {
    await tester.pumpWidget(_host(weeklyKm: const [12]));
    await tester.pumpAndSettle();

    expect(find.text('Week 1'), findsNWidgets(2)); // the end and the peak
    expect(find.text('12 km'), findsOneWidget);
  });

  testWidgets('long prices and large text fit a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 568),
          textScaler: TextScaler.linear(1.4),
        ),
        child: _host(
          options: const [
            TrialPlanOption(
              label: 'Yearly',
              price: 'Rp 1.299.000,00',
              period: 'year',
              perMonth: 'Rp 108.250/mo',
              fullPrice: 'Rp 2.388.000,00',
              badge: 'SAVE 46%',
              trialDays: 7,
            ),
            _monthly,
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('while plans load, the CTA waits and says why', (tester) async {
    await tester.pumpWidget(_host(options: const [], loading: true));

    expect(find.text('Try again'), findsNothing);
    final cta = find.widgetWithText(ElevatedButton, 'Loading plans');
    expect(tester.widget<ElevatedButton>(cta).onPressed, isNull);
  });

  testWidgets('no plans loaded: explains and offers a retry', (tester) async {
    var retried = false;
    await tester.pumpWidget(
      _host(options: const [], onRetry: () => retried = true),
    );

    expect(find.textContaining('couldn’t load the plans'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);
  });
}
