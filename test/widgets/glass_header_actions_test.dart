/// Header actions on liquid glass: related actions share one capsule, a lone
/// action is a circle, every action is tappable and labelled.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/glass_header_actions.dart';
import 'package:run_app/widgets/glass_surface.dart';

Widget _host(List<GlassHeaderAction> actions) => MaterialApp(
  theme: AppTheme.dark,
  home: Scaffold(
    appBar: AppBar(actions: [GlassHeaderActions(actions: actions)]),
  ),
);

void main() {
  testWidgets('two actions share one glass capsule and both fire', (t) async {
    final taps = <String>[];
    await t.pumpWidget(
      _host([
        GlassHeaderAction(
          icon: Icons.search,
          tooltip: 'Find runners',
          onPressed: () => taps.add('search'),
        ),
        GlassHeaderAction(
          icon: Icons.settings,
          tooltip: 'Settings',
          onPressed: () => taps.add('settings'),
        ),
      ]),
    );
    expect(find.byType(GlassSurface), findsOneWidget);
    expect(
      t.getSize(find.byType(GlassSurface)).width,
      greaterThan(GlassHeaderActions.height * 2),
    );

    await t.tap(find.byTooltip('Find runners'));
    await t.tap(find.byTooltip('Settings'));
    expect(taps, ['search', 'settings']);
  });

  testWidgets('a single action is a circle', (t) async {
    await t.pumpWidget(
      _host([
        GlassHeaderAction(
          icon: Icons.notifications,
          tooltip: 'Notifications',
          onPressed: () {},
        ),
      ]),
    );
    final size = t.getSize(find.byType(GlassSurface));
    expect(size.width, GlassHeaderActions.height);
    expect(size.height, GlassHeaderActions.height);
    expect(find.bySemanticsLabel('Notifications'), findsWidgets);
  });
}
