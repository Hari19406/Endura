// lib/screens/route_map_fullscreen_screen.dart
//
// Full-screen, zoomable view of a run's route. The inline maps on the post-run
// summary and Activity detail are static (they sit inside scrolling pages);
// tapping them opens this screen, where the map takes pinch-zoom, pan and the
// +/− / fit-route buttons. Same tiles, route line, start/finish markers and
// credit as the inline maps.

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../config/map_config.dart';
import '../theme/app_colors.dart';
import '../utils/map_tile_support.dart';
import '../widgets/map_attribution.dart';
import '../widgets/route_endpoint_markers.dart';
import '../widgets/stats/stats_card.dart' show StatsPalette;

class RouteMapFullscreenScreen extends StatefulWidget {
  final List<LatLng> route;

  /// Test seam: whether to load map tiles (defaults to "a MapTiler key is
  /// configured"). Without tiles the route still draws on the plain background.
  @visibleForTesting
  final bool? tilesEnabled;

  const RouteMapFullscreenScreen({
    super.key,
    required this.route,
    this.tilesEnabled,
  });

  /// Opens the full-screen map for [route]; no-op for an empty route.
  static Future<void> open(BuildContext context, List<LatLng> route) async {
    if (route.isEmpty) return;
    HapticFeedback.lightImpact();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => RouteMapFullscreenScreen(route: route),
      ),
    );
  }

  static const double minZoom = 3;
  static const double maxZoom = 19;

  @override
  State<RouteMapFullscreenScreen> createState() =>
      _RouteMapFullscreenScreenState();
}

class _RouteMapFullscreenScreenState extends State<RouteMapFullscreenScreen> {
  final MapController _map = MapController();
  late final OwnedNetworkTileProvider _tiles = OwnedNetworkTileProvider();
  late final TileErrorReporter _tileErrors = TileErrorReporter(
    _recordToCrashlytics,
  );

  static void _recordToCrashlytics(Object error, StackTrace? stack) {
    try {
      FirebaseCrashlytics.instance.recordError(
        error,
        stack,
        reason: 'maptiler_tile_load_failed',
        fatal: false,
      );
    } catch (_) {
      // Crashlytics unavailable (tests): never surface a tile failure.
    }
  }

  CameraFit get _routeFit => CameraFit.bounds(
    bounds: LatLngBounds.fromPoints(widget.route),
    padding: const EdgeInsets.fromLTRB(48, 96, 72, 72),
    maxZoom: 17,
  );

  void _zoomBy(double delta) {
    HapticFeedback.selectionClick();
    final cam = _map.camera;
    _map.move(
      cam.center,
      (cam.zoom + delta).clamp(
        RouteMapFullscreenScreen.minZoom,
        RouteMapFullscreenScreen.maxZoom,
      ),
    );
  }

  void _fitRoute() {
    HapticFeedback.selectionClick();
    _map.fitCamera(_routeFit);
  }

  @override
  void dispose() {
    _tiles.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tiles = widget.tilesEnabled ?? mapTilerKey.isNotEmpty;

    return Scaffold(
      backgroundColor: c.background,
      body: Stack(
        children: [
          FlutterMap(
            key: const Key('route-map-fullscreen'),
            mapController: _map,
            options: MapOptions(
              backgroundColor: c.background,
              initialCameraFit: _routeFit,
              minZoom: RouteMapFullscreenScreen.minZoom,
              maxZoom: RouteMapFullscreenScreen.maxZoom,
              // Pinch-zoom, pan, double-tap / fling — no rotation, so north
              // stays up like the inline maps.
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: [
              if (tiles)
                TileLayer(
                  urlTemplate: mapTilerStreetsUrl(isDark: isDark),
                  userAgentPackageName: mapUserAgentPackageName,
                  maxZoom: RouteMapFullscreenScreen.maxZoom,
                  tileProvider: _tiles,
                  errorTileCallback: (tile, error, stack) =>
                      _tileErrors.report(error, stack),
                ),
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: widget.route,
                    strokeWidth: 5,
                    color: StatsPalette.of(context).chart,
                    borderStrokeWidth: 2,
                    borderColor: c.surface,
                  ),
                ],
              ),
              MarkerLayer(markers: routeEndpointMarkers(widget.route)),
              const MapAttribution(),
            ],
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topLeft,
                child: _MapButton(
                  key: const Key('route-map-close'),
                  icon: PhosphorIconsRegular.x,
                  tooltip: 'Close map',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              // Clear of the map credit in the bottom-right corner.
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
              child: Align(
                alignment: Alignment.bottomRight,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MapButton(
                      key: const Key('route-map-zoom-in'),
                      icon: PhosphorIconsRegular.plus,
                      tooltip: 'Zoom in',
                      onTap: () => _zoomBy(1),
                    ),
                    const SizedBox(height: 8),
                    _MapButton(
                      key: const Key('route-map-zoom-out'),
                      icon: PhosphorIconsRegular.minus,
                      tooltip: 'Zoom out',
                      onTap: () => _zoomBy(-1),
                    ),
                    const SizedBox(height: 8),
                    _MapButton(
                      key: const Key('route-map-fit'),
                      icon: PhosphorIconsRegular.cornersOut,
                      tooltip: 'Show whole route',
                      onTap: _fitRoute,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _MapButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: c.surface,
        shape: CircleBorder(side: BorderSide(color: c.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 22, color: c.textPrimary),
          ),
        ),
      ),
    );
  }
}

/// Small "open full screen" chip for the corner of an inline route map.
class MapExpandHint extends StatelessWidget {
  const MapExpandHint({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      key: const Key('map-expand-hint'),
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: 0.85),
        shape: BoxShape.circle,
        border: Border.all(color: c.border),
      ),
      child: Icon(PhosphorIconsRegular.arrowsOut, size: 16, color: c.textPrimary),
    );
  }
}
