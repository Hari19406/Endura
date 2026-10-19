/// RouteMapPreview: real tiles behind the route when a MapTiler key is set,
/// the plain trace as fallback (and the only thing drawn without a key),
/// failed tiles never escaping as uncaught Flutter errors (main.dart reports
/// those to Crashlytics as fatal), and the map never stealing page scrolls.
library;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/utils/map_tile_support.dart';
import 'package:run_app/widgets/route_map_preview.dart';
import 'package:run_app/widgets/stats/stats_card.dart' show StatsPalette;

/// Every tile request fails, like an offline phone or a rejected key.
class _FailingClient extends http.BaseClient {
  int requests = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    return http.StreamedResponse(const Stream.empty(), 400);
  }
}

final _route = <Map<String, double>>[
  for (var i = 0; i <= 40; i++)
    {
      'lat': 12.97 + i * 0.0004,
      'lng': 77.59 + (i.isEven ? 0.0002 : 0) + i * 0.0003,
    },
];

const _fallbackKey = Key('fallback-trace');

Widget _host(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? AppTheme.dark,
  home: Scaffold(
    body: ListView(
      children: [
        SizedBox(height: 190, child: child),
        const SizedBox(height: 2000),
      ],
    ),
  ),
);

void main() {
  setUp(TileErrorReporter.resetSession);

  testWidgets('no MapTiler key: only the trace, no tile requests', (t) async {
    await t.pumpWidget(
      _host(
        RouteMapPreview(
          points: _route,
          fallback: const ColoredBox(key: _fallbackKey, color: Colors.black),
        ),
      ),
    );
    expect(find.byKey(_fallbackKey), findsOneWidget);
    expect(find.byType(FlutterMap), findsNothing);
    expect(find.bySemanticsLabel('Route map'), findsOneWidget);
  });

  testWidgets('with tiles: map over the trace, route line and both ends', (
    t,
  ) async {
    final client = _FailingClient();
    final provider = OwnedNetworkTileProvider(httpClient: client);
    await t.pumpWidget(
      _host(
        RouteMapPreview(
          points: _route,
          tilesEnabled: true,
          tileProvider: provider,
          tileErrorRecorder: (_, _) {},
          fallback: const ColoredBox(key: _fallbackKey, color: Colors.black),
        ),
        theme: AppTheme.light,
      ),
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.byKey(_fallbackKey), findsOneWidget); // still underneath

    final line = t.widget<PolylineLayer>(find.byType(PolylineLayer));
    expect(line.polylines.single.points, hasLength(_route.length));
    expect(line.polylines.single.color, StatsPalette.lightChart);

    final dots = t.widget<MarkerLayer>(find.byType(MarkerLayer)).markers;
    expect(dots.first.point.latitude, closeTo(_route.first['lat']!, 1e-9));
    expect(dots.last.point.latitude, closeTo(_route.last['lat']!, 1e-9));
    // Start = green dot, finish = checkered circle.
    expect(find.byKey(const Key('route-start-marker')), findsOneWidget);
    expect(find.byKey(const Key('route-finish-marker')), findsOneWidget);
    provider.close();
  });

  testWidgets('failed tiles: no uncaught Flutter error, reported once', (
    t,
  ) async {
    final client = _FailingClient();
    final provider = OwnedNetworkTileProvider(httpClient: client);
    var reports = 0;
    await t.pumpWidget(
      _host(
        RouteMapPreview(
          points: _route,
          tilesEnabled: true,
          tileProvider: provider,
          tileErrorRecorder: (_, _) => reports++,
          fallback: const ColoredBox(key: _fallbackKey, color: Colors.black),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(client.requests, greaterThan(0));
    expect(t.takeException(), isNull);
    expect(reports, 1);
    provider.close();
  });

  testWidgets('the map is static: a drag on it scrolls the page', (t) async {
    final provider = OwnedNetworkTileProvider(httpClient: _FailingClient());
    await t.pumpWidget(
      _host(
        RouteMapPreview(
          points: _route,
          tilesEnabled: true,
          tileProvider: provider,
          tileErrorRecorder: (_, _) {},
          fallback: const SizedBox.expand(),
        ),
      ),
    );
    await t.pump();
    final before = t.getTopLeft(find.byType(RouteMapPreview)).dy;
    await t.drag(find.byType(RouteMapPreview), const Offset(0, -150));
    await t.pump(const Duration(milliseconds: 300));
    expect(t.getTopLeft(find.byType(RouteMapPreview)).dy, lessThan(before));
    provider.close();
  });

  test('quiet image wrapper keeps cache identity of the wrapped image', () {
    const a = AssetImage('a.png');
    expect(const QuietErrorImageProvider(a), const QuietErrorImageProvider(a));
    expect(const QuietErrorImageProvider(a).hashCode, a.hashCode);
  });

  for (final (name, theme, style) in [
    ('dark', AppTheme.dark, 'streets-v2-dark'),
    ('light', AppTheme.light, 'streets-v2/'),
  ]) {
    testWidgets('$name theme: matching map style, app id and map credit', (
      t,
    ) async {
      final provider = OwnedNetworkTileProvider(httpClient: _FailingClient());
      await t.pumpWidget(
        _host(
          RouteMapPreview(
            points: _route,
            tilesEnabled: true,
            tileProvider: provider,
            tileErrorRecorder: (_, _) {},
            fallback: const SizedBox.expand(),
          ),
          theme: theme,
        ),
      );
      await t.pump();
      final tiles = t.widget<TileLayer>(find.byType(TileLayer));
      expect(tiles.urlTemplate, contains(style));
      expect(provider.headers['User-Agent'], contains('com.hari.endura'));
      expect(find.byKey(const Key('map-attribution')), findsOneWidget);
      expect(find.text('© OpenStreetMap'), findsOneWidget);
      provider.close();
    });
  }
}
