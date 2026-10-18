import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// (hours, minutes, seconds) the three drums are actually resting on.
(int, int, int) _wheels(WidgetTester tester) {
  final pickers = tester
      .widgetList<CupertinoPicker>(find.byType(CupertinoPicker))
      .map((p) => (p.scrollController! as FixedExtentScrollController))
      .toList();
  expect(pickers.length, 3);
  return (
    pickers[0].selectedItem,
    pickers[1].selectedItem,
    pickers[2].selectedItem,
  );
}

/// A first-timer lands on the run-time question; the wheel is behind the
/// "I have a recent ... time" link and only offers distances shorter than the
/// goal (5K / 10K / Half for a first marathon).
Future<void> _openTimeWheel(WidgetTester tester) async {
  expect(find.text('How long can you run\nwithout stopping?'), findsOneWidget);
  await tester.tap(find.text('I have a recent 5K, 10K or half time'));
  await _settle(tester);
  expect(find.text('Your recent\nshorter-race time'), findsOneWidget);
  expect(find.text('Marathon'), findsNothing);
}

void main() {
  testWidgets('the wheels follow the distance pill, matching the summary text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);

    // First marathon → weekly volume → runs → days → long-run day → time.
    await tester.tap(find.text('Train for your first marathon'));
    await _settle(tester);
    await tester.tap(find.text('20–35 km/week'));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Continue'));
      await _settle(tester);
    }
    await _openTimeWheel(tester);
    // Opens on Half (the longest distance shorter than a marathon):
    // 2h 18m 00s, label AND wheels.
    expect(find.textContaining('02h 18m 00s', findRichText: true), findsOneWidget);
    expect(_wheels(tester), (2, 18, 0));

    // Switching pills moves the wheels with the label.
    await tester.tap(find.text('10K'));
    await _settle(tester);
    expect(find.textContaining('01h 02m 00s', findRichText: true), findsOneWidget);
    expect(_wheels(tester), (1, 2, 0));

    await tester.tap(find.text('5K'));
    await _settle(tester);
    expect(find.textContaining('00h 30m 00s', findRichText: true), findsOneWidget);
    expect(_wheels(tester), (0, 30, 0));

    await tester.tap(find.text('Half'));
    await _settle(tester);
    expect(find.textContaining('02h 18m 00s', findRichText: true), findsOneWidget);
    expect(_wheels(tester), (2, 18, 0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching pills without touching a wheel keeps the VDOT '
      'provisional; scrolling a wheel makes it real', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);

    ({int vdot, bool provisional}) vdot() =>
        (tester.state(find.byType(OnboardingScreen)) as dynamic).debugVdot
            as ({int vdot, bool provisional});

    await tester.tap(find.text('Train for your first marathon'));
    await _settle(tester);
    await tester.tap(find.text('20–35 km/week'));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Continue'));
      await _settle(tester);
    }
    await _openTimeWheel(tester);
    expect(vdot().provisional, isTrue);

    for (final pill in const ['5K', '10K', 'Half']) {
      await tester.tap(find.text(pill));
      await _settle(tester);
      expect(vdot().provisional, isTrue, reason: 'after switching to $pill');
      expect(vdot().vdot, inInclusiveRange(32, 35), reason: pill);
    }

    // Actually scrolling a wheel is a real edit: no longer provisional.
    await tester.drag(find.byType(CupertinoPicker).at(1), const Offset(0, -88));
    await _settle(tester);
    expect(vdot().provisional, isFalse);
  });

  testWidgets('a time entered for one distance is never carried to another; '
      'each pill shows its own default or the athlete own time', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);
    ({int vdot, bool provisional}) vdot() =>
        (tester.state(find.byType(OnboardingScreen)) as dynamic).debugVdot
            as ({int vdot, bool provisional});
    int seconds() {
      final (h, m, s) = _wheels(tester);
      return h * 3600 + m * 60 + s;
    }

    await tester.tap(find.text('Train for your first marathon'));
    await _settle(tester);
    await tester.tap(find.text('20–35 km/week'));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Continue'));
      await _settle(tester);
    }
    await _openTimeWheel(tester);

    // Initial render: Half = 8280 s exactly (02h 18m 00s).
    expect(seconds(), 8280);
    expect(find.textContaining('02h 18m 00s', findRichText: true),
        findsOneWidget);

    // Enter a real 10K time.
    await tester.tap(find.text('10K'));
    await _settle(tester);
    expect(seconds(), 3720);
    await tester.drag(find.byType(CupertinoPicker).at(1), const Offset(0, -88));
    await _settle(tester);
    final typed = seconds();
    expect(typed, isNot(3720));
    expect(vdot().provisional, isFalse);

    // Switching to Half must NOT keep the 10K time.
    await tester.tap(find.text('Half'));
    await _settle(tester);
    expect(seconds(), 8280);
    expect(find.textContaining('02h 18m 00s', findRichText: true),
        findsOneWidget);
    expect(vdot().provisional, isTrue);

    // 5K shows its exact default too.
    await tester.tap(find.text('5K'));
    await _settle(tester);
    expect(seconds(), 1800);

    // Back to 10K: the athlete's own time is still theirs.
    await tester.tap(find.text('10K'));
    await _settle(tester);
    expect(seconds(), typed);
    expect(vdot().provisional, isFalse);
  });
}
