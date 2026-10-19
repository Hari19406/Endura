/// Full-screen route map: opens from a tap, draws the route + start/finish
/// markers, the +/− buttons zoom, "fit" returns to the whole route, close pops.
library;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:run_app/screens/route_map_fullscreen_screen.dart';
import 'package:run_app/theme/app_theme.dart';

final _route = <LatLng>[
  for (var i = 0; i <= 40; i++)
    LatLng(12.97 + i * 0.0004, 77.59 + (i.isEven ? 0.0002 : 0) + i * 0.0003),
];

double _zoom(WidgetTester t) {
  final ctx = t.element(find.byType(PolylineLayer));
  return MapCamera.of(ctx).zoom;
}

void main() {
  Future<void> pumpScreen(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: RouteMapFullscreenScreen(route: _route, tilesEnabled: false),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('draws the route, both markers and the map credit', (t) async {
    await pumpScreen(t);
    expect(find.byKey(const Key('route-map-fullscreen')), findsOneWidget);
    final line = t.widget<PolylineLayer>(find.byType(PolylineLayer));
    expect(line.polylines.single.points, hasLength(_route.length));
    expect(find.byKey(const Key('route-start-marker')), findsOneWidget);
    expect(find.byKey(const Key('route-finish-marker')), findsOneWidget);
    expect(find.byKey(const Key('map-attribution')), findsOneWidget);
  });

  testWidgets('zoom buttons change zoom; fit returns to the route', (t) async {
    await pumpScreen(t);
    final fitted = _zoom(t);

    await t.tap(find.byKey(const Key('route-map-zoom-in')));
    await t.pump();
    expect(_zoom(t), closeTo(fitted + 1, 1e-6));

    await t.tap(find.byKey(const Key('route-map-zoom-out')));
    await t.tap(find.byKey(const Key('route-map-zoom-out')));
    await t.pump();
    expect(_zoom(t), closeTo(fitted - 1, 1e-6));

    await t.tap(find.byKey(const Key('route-map-fit')));
    await t.pump();
    expect(_zoom(t), closeTo(fitted, 1e-6));
  });

  testWidgets('map accepts pinch/pan but not rotation', (t) async {
    await pumpScreen(t);
    final map = t.widget<FlutterMap>(find.byType(FlutterMap));
    final flags = map.options.interactionOptions.flags;
    expect(flags & InteractiveFlag.pinchZoom, isNonZero);
    expect(flags & InteractiveFlag.drag, isNonZero);
    expect(flags & InteractiveFlag.rotate, 0);
  });

  testWidgets('open() pushes the screen; close pops it', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => RouteMapFullscreenScreen.open(context, _route),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(RouteMapFullscreenScreen), findsOneWidget);

    await t.tap(find.byKey(const Key('route-map-close')));
    await t.pumpAndSettle();
    expect(find.byType(RouteMapFullscreenScreen), findsNothing);
  });

  testWidgets('empty route never opens', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => RouteMapFullscreenScreen.open(context, const []),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(RouteMapFullscreenScreen), findsNothing);
  });
}
