// lib/widgets/route_map_preview.dart
//
// Static (non-interactive) map preview of a run's route on real MapTiler
// tiles — theme-aware streets style, the camera fitted to the route, the
// route line on top, start / finish dots.
//
// The [fallback] (e.g. the plain route trace) is painted underneath and the
// map background is transparent, so while tiles load — or if they cannot load
// at all (offline, blocked key) — the route is still visible instead of a
// blank grey box.

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../config/map_config.dart';
import '../theme/app_colors.dart';
import '../utils/map_tile_support.dart';
import 'stats/stats_card.dart' show StatsPalette;
import 'map_attribution.dart';

class RouteMapPreview extends StatefulWidget {
  /// Route as `{lat, lng}` maps (the app's decoded polyline format).
  final List<Map<String, double>> points;

  /// Shown beneath the map: visible until tiles arrive and if they fail.
  final Widget fallback;

  /// Test seam: where a failed tile is reported (once per session).
  @visibleForTesting
  final void Function(Object error, StackTrace? stack)? tileErrorRecorder;

  /// Test seam: the tile provider (defaults to a network provider owned and
  /// closed by this widget).
  @visibleForTesting
  final OwnedNetworkTileProvider? tileProvider;

  /// Whether to load map tiles at all. Defaults to "a MapTiler key is
  /// configured": without one every request fails, so only [fallback] shows.
  final bool? tilesEnabled;

  const RouteMapPreview({
    super.key,
    required this.points,
    required this.fallback,
    this.tileErrorRecorder,
    this.tileProvider,
    this.tilesEnabled,
  });

  /// Padding between the route and the edge of the preview.
  static const EdgeInsets fitPadding = EdgeInsets.all(28);

  /// Never zoom in further than street level, even for a tiny / one-spot
  /// route.
  static const double maxFitZoom = 17;

  @override
  State<RouteMapPreview> createState() => _RouteMapPreviewState();
}

class _RouteMapPreviewState extends State<RouteMapPreview> {
  /// One provider for this preview's lifetime, reused across rebuilds.
  late final OwnedNetworkTileProvider _tiles =
      widget.tileProvider ?? OwnedNetworkTileProvider();

  late final TileErrorReporter _tileErrors = TileErrorReporter(
    widget.tileErrorRecorder ?? _recordToCrashlytics,
  );

  late final List<LatLng> _route = [
    for (final p in widget.points) LatLng(p['lat']!, p['lng']!),
  ];

  static void _recordToCrashlytics(Object error, StackTrace? stack) {
    try {
      FirebaseCrashlytics.instance.recordError(
        error,
        stack,
        reason: 'maptiler_tile_load_failed',
        fatal: false,
      );
    } catch (_) {
      // Crashlytics unavailable (tests / misconfigured build): never let a
      // tile failure surface as an app error.
    }
  }

  @override
  void dispose() {
    // Only close what this widget created.
    if (widget.tileProvider == null) _tiles.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (!(widget.tilesEnabled ?? mapTilerKey.isNotEmpty)) {
      return Semantics(
        container: true,
        image: true,
        label: 'Route map',
        child: widget.fallback,
      );
    }

    return Semantics(
      container: true,
      image: true,
      label: 'Route map',
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.fallback,
          // Static preview: no gestures, so the page keeps scrolling when a
          // finger lands on the map.
          IgnorePointer(
            child: FlutterMap(
              key: const Key('route-map-preview'),
              options: MapOptions(
                backgroundColor: Colors.transparent,
                initialCameraFit: CameraFit.bounds(
                  bounds: LatLngBounds.fromPoints(_route),
                  padding: RouteMapPreview.fitPadding,
                  maxZoom: RouteMapPreview.maxFitZoom,
                ),
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.none,
                ),
              ),
              children: [
                TileLayer(
                  urlTemplate: mapTilerStreetsUrl(isDark: isDark),
                  userAgentPackageName: mapUserAgentPackageName,
                  maxZoom: 19,
                  tileProvider: _tiles,
                  errorTileCallback: (tile, error, stack) =>
                      _tileErrors.report(error, stack),
                ),
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _route,
                      strokeWidth: 4,
                      color: p.chart,
                      borderStrokeWidth: 2,
                      borderColor: c.surface,
                    ),
                  ],
                ),
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: _route.first,
                      radius: 6,
                      color: c.success,
                      borderStrokeWidth: 2,
                      borderColor: c.surface,
                    ),
                    CircleMarker(
                      point: _route.last,
                      radius: 6,
                      color: p.chart,
                      borderStrokeWidth: 2,
                      borderColor: c.surface,
                    ),
                  ],
                ),
                const MapAttribution(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
