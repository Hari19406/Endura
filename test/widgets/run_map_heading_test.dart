import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/widgets/run_map_heading.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  _colorTests();
  testWidgets('compass badge shows the direction at the top and toggles', (
    tester,
  ) async {
    final frame = ValueNotifier<MapHeadingFrame?>(
      const MapHeadingFrame(
        position: LatLng(0, 0),
        mapRotation: -90,
        beamAngle: 0,
        topBearing: 90,
        northUp: false,
      ),
    );
    var taps = 0;
    await tester.pumpWidget(
      _host(MapCompassBadge(frame: frame, onTap: () => taps++)),
    );
    expect(find.text('E'), findsOneWidget);

    await tester.tap(find.byKey(const Key('run-compass')));
    expect(taps, 1);

    frame.value = const MapHeadingFrame(
      position: LatLng(0, 0),
      mapRotation: 0,
      beamAngle: 90,
      topBearing: 0,
      northUp: true,
    );
    await tester.pump();
    expect(find.text('N'), findsOneWidget);
  });

  testWidgets('position dot renders without an arrow icon', (tester) async {
    await tester.pumpWidget(_host(const HeadingDotMarker(beamAngle: 45)));
    expect(find.byKey(const Key('run-position-dot')), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
  });
}

void _colorTests() {
  test('dot is a pink-leaning mix of the brand pink and purple', () {
    final dot = mapDotColor();
    final pink = AppColors.dark.heroGradientStart;
    final purple = AppColors.dark.heroGradientEnd;
    // Closer to the pink than to the purple.
    expect((dot.r - pink.r).abs(), lessThan((dot.r - purple.r).abs()));
    expect(dot, isNot(pink));
    expect(dot, isNot(purple));
  });

  test('ring is the same hue, lighter than the dot', () {
    expect(
      mapDotRingColor().computeLuminance(),
      greaterThan(mapDotColor().computeLuminance()),
    );
  });
}
