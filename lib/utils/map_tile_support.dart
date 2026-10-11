// lib/utils/map_tile_support.dart
//
// Small helpers for the Record tab's live map and its pre-run GPS warm-up:
//
//  • [OwnedNetworkTileProvider] — one tile provider per screen, reused across
//    rebuilds. flutter_map's TileLayer closes its provider's HTTP client when
//    the layer unmounts; this subclass ignores that so the owning State can
//    keep reusing it (e.g. after the map is swapped out for the permission
//    view and back) and closes it once, in its own dispose().
//  • [TileErrorReporter] — reports a failed map tile once per app session
//    instead of once per tile (an offline device fails every tile).
//  • [GpsWarmupGate] — owns the pre-run GPS stream and keeps it open only
//    while the Record tab is visible, the app is in the foreground, and the
//    screen is ready to start a run with location permission.

import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';

class OwnedNetworkTileProvider extends NetworkTileProvider {
  OwnedNetworkTileProvider({super.headers, super.httpClient});

  bool _closed = false;
  bool get isClosed => _closed;

  /// Called by TileLayer when it unmounts — deliberately a no-op, the owner
  /// may mount the layer again with this same provider.
  @override
  void dispose() {}

  /// Called by the owning State's dispose().
  void close() {
    if (_closed) return;
    _closed = true;
    super.dispose();
  }
}

class TileErrorReporter {
  /// Receives at most one error per session.
  final void Function(Object error, StackTrace? stack) record;

  TileErrorReporter(this.record);

  bool _reported = false;

  /// Shared across screens: one report per app session.
  static bool _reportedThisSession = false;

  void report(Object error, StackTrace? stack) {
    if (_reported || _reportedThisSession) return;
    _reported = true;
    _reportedThisSession = true;
    record(error, stack);
  }

  /// Test seam: start a fresh "session".
  static void resetSession() => _reportedThisSession = false;
}

class GpsWarmupGate {
  /// Minimum movement between warm-up fixes, in metres. The warm-up only
  /// keeps the map centred before a run, so sub-5 m jitter is noise.
  static const int distanceFilterMeters = 5;

  static const LocationSettings locationSettings = LocationSettings(
    accuracy: LocationAccuracy.bestForNavigation,
    distanceFilter: distanceFilterMeters,
  );

  /// Opens the position stream (Geolocator in the app; a fake in tests).
  final Stream<Position> Function() openStream;
  final void Function(Position position) onPosition;
  final void Function(Object error)? onError;

  GpsWarmupGate({
    required this.openStream,
    required this.onPosition,
    this.onError,
    bool tabActive = true,
  }) : _tabActive = tabActive;

  StreamSubscription<Position>? _sub;
  bool _tabActive;
  bool _foreground = true;
  bool _enabled = false;

  bool get isListening => _sub != null;

  /// Record tab visible?
  void setTabActive(bool value) {
    _tabActive = value;
    _sync();
  }

  /// App in the foreground?
  void setForeground(bool value) {
    _foreground = value;
    _sync();
  }

  /// Ready to start a run with location permission (the screen's old
  /// start/stop-warm-up calls map onto this).
  void setEnabled(bool value) {
    _enabled = value;
    _sync();
  }

  void _sync() {
    final want = _tabActive && _foreground && _enabled;
    if (want && _sub == null) {
      _sub = openStream().listen(
        onPosition,
        onError: (Object e) => onError?.call(e),
        cancelOnError: false,
      );
    } else if (!want && _sub != null) {
      _sub!.cancel();
      _sub = null;
    }
  }

  void dispose() {
    _enabled = false;
    _sync();
  }
}
