/// Regression: secondary screens drew an opaque header strip (the theme's
/// `c.background` AppBar) above the ambient glow, which started below it.
/// The glow now runs behind a transparent header, while SafeArea still keeps
/// the content below the header.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/feedback_screen.dart';
import 'package:run_app/screens/milestones_screen.dart';
import 'package:run_app/screens/notifications_screen.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/ambient_scaffold.dart';

void main() {
  final screens = <String, Widget>{
    'Notifications': const NotificationsScreen(),
    'Milestones': const MilestonesScreen(achievements: []),
    'Feedback': const FeedbackScreen(),
  };

  for (final (theme, data) in [
    ('dark', AppTheme.dark),
    ('light', AppTheme.light),
  ]) {
    for (final entry in screens.entries) {
      testWidgets('${entry.key} ($theme): glow behind a transparent header, '
          'content below it', (t) async {
        await t.pumpWidget(MaterialApp(theme: data, home: entry.value));
        await t.pump();

        final scaffold = t.widget<Scaffold>(
          find.descendant(
            of: find.byType(AmbientScaffold),
            matching: find.byType(Scaffold),
          ),
        );
        expect(scaffold.extendBodyBehindAppBar, isTrue);

        final bar = t.widget<AppBar>(find.byType(AppBar));
        expect(bar.backgroundColor, Colors.transparent);
        expect(bar.scrolledUnderElevation, 0);

        // The glow layer starts at the very top of the screen…
        final glowTop = t
            .getTopLeft(
              find
                  .descendant(
                    of: find.byType(AmbientScaffold),
                    matching: find.byType(Stack),
                  )
                  .first,
            )
            .dy;
        expect(glowTop, 0);

        // …while the content still starts below the header.
        final barBottom = t.getBottomLeft(find.byType(AppBar)).dy;
        final safe = find
            .descendant(
              of: find.byType(AmbientScaffold),
              matching: find.byType(SafeArea),
            )
            .first;
        // The screen's own body is the SafeArea's child.
        final content = find.byWidget(t.widget<SafeArea>(safe).child);
        expect(t.getTopLeft(content.first).dy, greaterThanOrEqualTo(barBottom));
      });
    }
  }
}
