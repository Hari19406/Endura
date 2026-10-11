/// Record tab map / GPS warm-up: the warm-up stream only runs while the tab
/// is visible, the app is foregrounded and the screen is ready; the tile
/// provider survives TileLayer unmounts and is closed once by its owner; a
/// failed tile is reported once per session.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:run_app/screens/main_screen.dart';
import 'package:run_app/screens/run_screen.dart';
import 'package:run_app/utils/map_tile_support.dart';

Position _pos(double lat) => Position(
  latitude: lat,
  longitude: 77.59,
  timestamp: DateTime(2026, 10, 12),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

/// A position source that records how often it is opened and whether
/// anyone is currently listening.
class _FakeGps {
  int opens = 0;
  StreamController<Position>? controller;

  Stream<Position> open() {
    opens++;
    controller = StreamController<Position>();
    return controller!.stream;
  }

  bool get hasListener => controller?.hasListener ?? false;
}

class _TrackingClient extends http.BaseClient {
  int closes = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(const Stream.empty(), 404);

  @override
  void close() => closes++;
}

void main() {
  group('GpsWarmupGate', () {
    late _FakeGps gps;
    late List<Position> received;
    late GpsWarmupGate gate;

    setUp(() {
      gps = _FakeGps();
      received = [];
      gate = GpsWarmupGate(openStream: gps.open, onPosition: received.add);
    });

    test('closed until the screen is ready, then opens once', () {
      expect(gate.isListening, isFalse);
      expect(gps.opens, 0);
      gate.setEnabled(true);
      expect(gate.isListening, isTrue);
      gate.setEnabled(true); // idempotent
      expect(gps.opens, 1);
    });

    test('tab hidden → stream cancelled; tab shown → reopened', () {
      gate.setEnabled(true);
      expect(gps.hasListener, isTrue);
      gate.setTabActive(false);
      expect(gate.isListening, isFalse);
      expect(gps.hasListener, isFalse);
      gate.setTabActive(true);
      expect(gate.isListening, isTrue);
      expect(gps.opens, 2);
    });

    test('app backgrounded → cancelled; foregrounded → resumed', () {
      gate.setEnabled(true);
      gate.setForeground(false);
      expect(gps.hasListener, isFalse);
      gate.setForeground(true);
      expect(gate.isListening, isTrue);
    });

    test('a hidden tab stays closed even when the screen becomes ready', () {
      final hidden = GpsWarmupGate(
        openStream: gps.open,
        onPosition: received.add,
        tabActive: false,
      );
      hidden.setEnabled(true);
      expect(hidden.isListening, isFalse);
      expect(gps.opens, 0);
    });

    test('starting a run (disabled) stops it even on the visible tab', () {
      gate.setEnabled(true);
      gate.setEnabled(false);
      expect(gps.hasListener, isFalse);
    });

    test('positions are delivered while open; dispose cancels', () async {
      gate.setEnabled(true);
      gps.controller!.add(_pos(12.97));
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      gate.dispose();
      expect(gps.hasListener, isFalse);
    });

    test('warm-up fixes are filtered to ~5 m of movement', () {
      expect(GpsWarmupGate.distanceFilterMeters, 5);
      expect(GpsWarmupGate.locationSettings.distanceFilter, 5);
    });
  });

  testWidgets('the shell tells the Record screen whether its tab is visible', (
    t,
  ) async {
    await t.pumpWidget(const SizedBox());
    final context = t.element(find.byType(SizedBox));
    RunScreen build(bool active) =>
        RunScreenWrapper(
              onRunCompleted: () {},
              freeRunSignal: ValueNotifier(0),
              isTabActive: active,
            ).build(context)
            as RunScreen;
    expect(build(true).isTabActive, isTrue);
    expect(build(false).isTabActive, isFalse);
    expect(const RunScreen().isTabActive, isTrue); // standalone default
  });

  group('OwnedNetworkTileProvider', () {
    test('TileLayer-style dispose leaves it usable; close() closes once', () {
      final client = _TrackingClient();
      final provider = OwnedNetworkTileProvider(httpClient: client);
      provider.dispose(); // what TileLayer calls on unmount
      expect(client.closes, 0);
      expect(provider.isClosed, isFalse);
      provider.close();
      provider.close();
      expect(client.closes, 1);
      expect(provider.isClosed, isTrue);
    });

    testWidgets('one provider is reused across a map unmount / remount', (
      t,
    ) async {
      final client = _TrackingClient();
      final provider = OwnedNetworkTileProvider(httpClient: client);
      Widget map(bool show) => MaterialApp(
        home: SizedBox(
          width: 300,
          height: 300,
          child: show
              ? FlutterMap(
                  options: const MapOptions(
                    initialCenter: LatLng(12.97, 77.59),
                    initialZoom: 15,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: 'https://example.invalid/{z}/{x}/{y}.png',
                      tileProvider: provider,
                    ),
                  ],
                )
              : const SizedBox(),
        ),
      );
      await t.pumpWidget(map(true));
      await t.pumpWidget(map(false)); // TileLayer disposed
      expect(client.closes, 0);
      await t.pumpWidget(map(true)); // same provider mounted again
      expect(
        t.widget<TileLayer>(find.byType(TileLayer)).tileProvider,
        same(provider),
      );
      expect(provider.isClosed, isFalse);
      await t.pumpWidget(const SizedBox());
      provider.close();
      expect(client.closes, 1);
    });
  });

  group('TileErrorReporter', () {
    setUp(TileErrorReporter.resetSession);

    test('reports the first failed tile only', () {
      final recorded = <Object>[];
      final reporter = TileErrorReporter((e, _) => recorded.add(e));
      for (var i = 0; i < 50; i++) {
        reporter.report(StateError('tile $i'), null);
      }
      expect(recorded, hasLength(1));
    });

    test('once per session across screens', () {
      final recorded = <Object>[];
      TileErrorReporter((e, _) => recorded.add(e)).report('a', null);
      TileErrorReporter((e, _) => recorded.add(e)).report('b', null);
      expect(recorded, ['a']);
    });
  });
}
