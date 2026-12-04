/// Onboarding audit fixes: progress ring to 100%, answer rows announced as
/// selectable buttons, and the re-plan flow's ✕ / back targets.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('build ring climbs, holds below 100% while saving, then 100%', (
    tester,
  ) async {
    final save = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OPageBuildPlan(
            headline: 'Building your plan',
            steps: const ['One', 'Two', 'Three', 'Saving your plan'],
            onComplete: () => save.future,
            onContinueAnyway: () {},
          ),
        ),
      ),
    );

    int pct() {
      final node = tester.getSemantics(
        find.byKey(const Key('build-plan-ring')),
      );
      return int.parse(node.value.replaceAll(RegExp(r'[^0-9]'), ''));
    }

    await tester.pump(const Duration(milliseconds: 900));
    final early = pct();
    // Steps check off, then the save step creeps but never reaches 100.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    final saving = pct();
    expect(saving, greaterThan(early));
    expect(saving, lessThan(100));

    save.complete(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(pct(), 100);
  });

  testWidgets('goal rows are announced as buttons with selected state', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OPageGoal(
            selected: '5k',
            isFirstTimer: true,
            onOpenRaceFunnel: () {},
            onSelectFirstTimer: (_) {},
          ),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.text('Train for your first 5K')),
      containsSemantics(isButton: true, isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('Train for your first 10K')),
      containsSemantics(isButton: true, isSelected: false),
    );
    // The half shows "21" (km), not an icon; "Coming soon" rows stay.
    expect(find.text('21'), findsOneWidget);
    expect(find.text('Return from injury'), findsOneWidget);
  });

  testWidgets('re-plan flow pushed from the app shows ✕ and a 48px Back', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OnboardingScreen(
                      shortenedMode: true,
                      onComplete: () {},
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final close = find.byKey(const Key('onboarding-close'));
    expect(close, findsOneWidget);
    final back = find.byKey(const Key('onboarding-back'));
    expect(tester.getSize(back).height, greaterThanOrEqualTo(48));

    // First question: ✕ leaves straight away (nothing answered yet).
    await tester.tap(close);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('open'), findsOneWidget);
  });
}
