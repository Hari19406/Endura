/// Regression: the You → Stats week arrows were tiny tap targets — the "next"
/// arrow had no minimum size at all and "previous" was 28×28.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/widgets/week_nav_arrow.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: Scaffold(
    body: Center(child: Row(mainAxisSize: MainAxisSize.min, children: [child])),
  ),
);

void main() {
  for (final forward in [false, true]) {
    final name = forward ? 'next' : 'previous';

    testWidgets('$name arrow is at least 48×48 when enabled', (t) async {
      await t.pumpWidget(_host(WeekNavArrow(forward: forward, onPressed: () {})));
      final size = t.getSize(find.byType(WeekNavArrow));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });

    testWidgets('$name arrow keeps its 48×48 target when disabled', (t) async {
      await t.pumpWidget(_host(WeekNavArrow(forward: forward)));
      final size = t.getSize(find.byType(WeekNavArrow));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });
  }

  testWidgets('a tap near the edge of the target still registers', (t) async {
    var taps = 0;
    await t.pumpWidget(_host(WeekNavArrow(forward: true, onPressed: () => taps++)));
    final rect = t.getRect(find.byType(WeekNavArrow));
    // 4px in from the corner — well outside the 20px chevron glyph.
    await t.tapAt(rect.topLeft + const Offset(4, 4));
    expect(taps, 1);
  });

  testWidgets('disabled arrow ignores taps; tooltips name the direction', (
    t,
  ) async {
    await t.pumpWidget(_host(const WeekNavArrow(forward: true)));
    expect(t.widget<IconButton>(find.byType(IconButton)).onPressed, isNull);
    expect(find.byTooltip('Next week'), findsOneWidget);

    await t.pumpWidget(_host(WeekNavArrow(forward: false, onPressed: () {})));
    expect(find.byTooltip('Previous week'), findsOneWidget);
  });

  testWidgets('meets the Android tap-target guideline', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(_host(WeekNavArrow(forward: false, onPressed: () {})));
    await expectLater(t, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });
}
