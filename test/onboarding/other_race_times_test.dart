/// The current-time page's other times: the add link, the rows below the wheel,
/// the gap note, and the page scrolling under the floating Continue button.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/core/race_times.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/other_race_times.dart';

const _main = RaceTimeEntry(distance: '5k', seconds: 20 * 60 + 38);
const _tenK = RaceTimeEntry(distance: '10k', seconds: 47 * 60);
const _slowTenK = RaceTimeEntry(distance: '10k', seconds: 49 * 60 + 30);

Widget _section({
  RaceTimeEntry? main = _main,
  List<RaceTimeEntry> others = const [],
  void Function(String, int)? onSaved,
  ValueChanged<String>? onRemoved,
  ValueChanged<bool>? onGapAnswered,
}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: OtherRaceTimes(
        mainTime: main,
        distances: kRaceTimeDistances,
        others: others,
        gap: widestRaceTimeGap([?main, ...others]),
        suggestSeconds: (_) => 45 * 60,
        onSaved: onSaved ?? (_, _) {},
        onRemoved: onRemoved ?? (_) {},
        onGapAnswered: onGapAnswered ?? (_) {},
      ),
    ),
  ),
);

void main() {
  group('add link', () {
    testWidgets('waits until the wheel holds a real time', (tester) async {
      await tester.pumpWidget(_section(main: null));
      expect(find.text('Add a time for another distance'), findsNothing);

      await tester.pumpWidget(_section());
      expect(find.text('Add a time for another distance'), findsOneWidget);
      expect(
        find.text('Optional · makes your paces more accurate'),
        findsOneWidget,
      );
    });

    testWidgets('goes away when every distance has a time', (tester) async {
      await tester.pumpWidget(
        _section(
          others: const [
            RaceTimeEntry(distance: '10k', seconds: 2820),
            RaceTimeEntry(distance: 'half', seconds: 6600),
            RaceTimeEntry(distance: 'marathon', seconds: 14400),
          ],
        ),
      );
      expect(find.byKey(const ValueKey('add-race-time')), findsNothing);
    });
  });

  testWidgets('adding: main distance greyed, save needs a wheel move', (
    tester,
  ) async {
    String? savedDistance;
    int? savedSeconds;
    await tester.pumpWidget(
      _section(
        onSaved: (d, s) {
          savedDistance = d;
          savedSeconds = s;
        },
      ),
    );
    await tester.tap(find.byKey(const ValueKey('add-race-time')));
    await tester.pumpAndSettle();

    expect(find.text('Another distance'), findsOneWidget);
    final save = find.byKey(const ValueKey('race-time-save'));
    expect(tester.widget<ElevatedButton>(save).onPressed, isNull);

    await tester.drag(
      find.byType(CupertinoPicker).at(1),
      const Offset(0, 72),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<ElevatedButton>(save).onPressed, isNotNull);
    expect(find.text('Add 10K time'), findsOneWidget);

    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(savedDistance, '10k');
    expect(savedSeconds, lessThan(45 * 60));
  });

  testWidgets('a row shows its time and removes with the x', (tester) async {
    String? removed;
    await tester.pumpWidget(
      _section(others: const [_tenK], onRemoved: (d) => removed = d),
    );

    expect(find.text('OTHER TIMES'), findsOneWidget);
    expect(find.text('47:00'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove 10K time'));
    expect(removed, '10k');
  });

  group('gap note', () {
    testWidgets('your times: speed ahead of endurance', (tester) async {
      await tester.pumpWidget(_section(others: const [_tenK]));
      expect(find.text('Your 5K is ahead of your 10K'), findsOneWidget);
      expect(find.byKey(const ValueKey('gap-real')), findsNothing);
    });

    testWidgets('times that agree line up', (tester) async {
      final predicted = widestRaceTimeGap([
        _main,
        _tenK,
      ])!.predictedLongerSeconds;
      await tester.pumpWidget(
        _section(
          others: [RaceTimeEntry(distance: '10k', seconds: predicted)],
        ),
      );
      expect(find.text('Your times line up'), findsOneWidget);
    });

    testWidgets('a very big gap asks, and reports the answer', (tester) async {
      bool? answer;
      await tester.pumpWidget(
        _section(others: const [_slowTenK], onGapAnswered: (a) => answer = a),
      );
      expect(
        find.text("That's a big gap. Was your 10K a normal day?"),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('gap-tough')));
      expect(answer, isFalse);
      await tester.tap(find.byKey(const ValueKey('gap-real')));
      expect(answer, isTrue);
    });

    testWidgets('no note with one time', (tester) async {
      await tester.pumpWidget(_section());
      expect(find.textContaining('usually means'), findsNothing);
    });
  });

  group('OPageBestTime', () {
    Widget page({Set<String> taken = const {}, ValueChanged<String>? onDist}) =>
        MaterialApp(
          home: Scaffold(
            body: OPageBestTime(
              distance: '5k',
              hours: 0,
              minutes: 20,
              seconds: 38,
              onDistChanged: onDist ?? (_) {},
              onHoursChanged: (_) {},
              onMinsChanged: (_) {},
              onSecsChanged: (_) {},
              takenDistances: taken,
              bottomInset: 112,
              otherTimes: const SizedBox(height: 900, key: ValueKey('tall')),
            ),
          ),
        );

    testWidgets('long content scrolls instead of overflowing', (tester) async {
      await tester.pumpWidget(page());
      expect(tester.takeException(), isNull);
      expect(find.byType(SingleChildScrollView), findsWidgets);
      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
    });

    testWidgets('a distance with a time below cannot be picked on top', (
      tester,
    ) async {
      final picked = <String>[];
      await tester.pumpWidget(page(taken: const {'10k'}, onDist: picked.add));
      await tester.tap(find.text('10K'));
      await tester.tap(find.text('Half'));
      expect(picked, ['half']);
    });
  });
}
