// Drives the REAL OnboardingScreen through the "Upcoming race" funnel's first
// page (race details: distance, date, optional name) and on into the
// questionnaire.
//
// Originally a regression test for a reported bug: after picking a race,
// onboarding bounced back to the previous page and looped. The race list it
// used to go through is gone; the same forward-progress assertions now run
// through the race-details page. No Supabase needed: race details is fully
// local.
//
// NOTE: OnboardingScreen runs a perpetually-repeating AnimationController
// (`_loopCtrl..repeat()`) for a background loop effect, so `pumpAndSettle()`
// never settles here — it waits for ALL animations to finish, which this one
// never does. Every wait below uses explicit `pump(duration)` calls instead.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';

const _goalTitle = 'What are you\ntraining for?';
const _raceDetailsTitle = 'Tell us about\nyour race';
const _weeklyVolumeTitle = 'How much do you run\nin a typical week?';
const _raceGoalTitle = "What do you want\nfrom race day?";
const _runsPerWeekTitle = 'How often do you\nwant to run?';

Future<void> _settle(WidgetTester tester) async {
  // Covers the 320ms page slide and the date-picker dialog with headroom,
  // without waiting on the infinite loop animation.
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _onRaceDetails(String text) => find.descendant(
  of: find.byType(OPageRaceDetails),
  matching: find.text(text),
);

/// On the race-details page: pick [distance], take the date picker's default
/// (the distance's earliest date) when no date is set yet, then Continue.
Future<void> _enterRace(WidgetTester tester, String distance) async {
  await tester.tap(_onRaceDetails(distance));
  await tester.pump();
  if (_onRaceDetails('Pick a date').evaluate().isNotEmpty) {
    await tester.tap(_onRaceDetails('Pick a date'));
    await _settle(tester);
    await tester.tap(find.text('OK'));
    await _settle(tester);
  }
  await tester.tap(find.text('Continue'));
  await _settle(tester);
}

void main() {
  testWidgets('entering a race advances to experience and does not bounce '
      'back to the goal page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);

    expect(find.text(_goalTitle), findsOneWidget);
    await tester.tap(find.text('Upcoming race'));
    await _settle(tester);

    expect(find.text(_raceDetailsTitle), findsOneWidget);
    // Nothing picked: the date field waits for a distance.
    expect(_onRaceDetails('Pick a distance first'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Regression Test Marathon');
    await tester.pump();
    await _enterRace(tester, 'Marathon');

    expect(find.text(_goalTitle), findsNothing);
    expect(find.text(_raceDetailsTitle), findsNothing);
    expect(
      find.textContaining('experience?'),
      findsOneWidget,
      reason: 'expected to land on the experience question, not loop back',
    );

    // A further settle must not silently walk it back to page 0.
    await _settle(tester);
    expect(find.textContaining('experience?'), findsOneWidget);
    expect(find.text(_goalTitle), findsNothing);

    // ── Experience → race goal → weekly volume → runs per week ──────────
    await tester.tap(find.text('Regular runner'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    expect(find.text(_raceGoalTitle), findsOneWidget);
    // 'finish' keeps _needsTargetTime false, so the target-time page is
    // skipped and weekly volume follows.
    await tester.tap(find.text('Just complete it'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    expect(find.text(_weeklyVolumeTitle), findsOneWidget);
    await tester.tap(find.text('20–35 km/week'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    expect(find.text(_runsPerWeekTitle), findsOneWidget);
    expect(find.text('YOUR PLAN AT A GLANCE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Tier gating through race details: a 5K runner picks the 0 km tier, goes
  // back and switches to a longer distance. The half / marathon need a base,
  // so the selection is lifted to the distance's lowest tier. The 5K's date
  // (4 weeks out) is too close for the longer race, so it is cleared and has
  // to be picked again.
  for (final (chip, minLabel, note) in const [
    ('Half', '10–20 km/week', 'at least 15 km/week'),
    ('Marathon', '20–35 km/week', 'at least 25 km/week'),
  ]) {
    testWidgets('race details: switching 5K/0 km to $chip lifts the tier', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(home: OnboardingScreen(onComplete: () {})),
      );
      await _settle(tester);

      await tester.tap(find.text('Upcoming race'));
      await _settle(tester);
      await _enterRace(tester, '5K');
      await tester.tap(find.text('Regular runner'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await _settle(tester);
      await tester.tap(find.text('Just complete it'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await _settle(tester);
      expect(find.text(_weeklyVolumeTitle), findsOneWidget);
      await tester.tap(find.text('0 km/week'));
      await tester.pump();

      // Back to race details (weekly volume → race goal → experience → race
      // details) and switch distance.
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byIcon(PhosphorIconsRegular.caretLeft));
        await _settle(tester);
      }
      expect(find.text(_raceDetailsTitle), findsOneWidget);
      await tester.tap(_onRaceDetails(chip));
      await tester.pump();
      // The 4-week 5K date no longer fits: cleared, with the reason shown.
      expect(
        find.descendant(
          of: find.byType(OPageRaceDetails),
          matching: find.textContaining('needs at least'),
        ),
        findsOneWidget,
      );
      await _enterRace(tester, chip);

      await tester.tap(find.text('Regular runner'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await _settle(tester);
      await tester.tap(find.text('Just complete it'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await _settle(tester);

      expect(find.text(_weeklyVolumeTitle), findsOneWidget);
      expect(find.text('0 km/week'), findsNothing);
      expect(find.text(minLabel), findsOneWidget);
      expect(find.textContaining(note), findsOneWidget);
      // The old 0 km pick was lifted onto the lowest allowed tier, so exactly
      // one row shows as selected without the athlete touching anything.
      expect(find.byIcon(PhosphorIconsFill.checkCircle), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
