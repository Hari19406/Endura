/// DevicePairingScreen with Bluetooth off: asks Android to turn it on, shows
/// the Bluetooth-off state (no scan) when declined, retries into a scan when
/// accepted, survives the native "Bluetooth must be turned on" startScan
/// error, and blocks Connect when Bluetooth went off after scanning.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/device_pairing_screen.dart';
import 'package:run_app/theme/app_colors.dart';

/// Stands in for the native flutter_blue_plus plugin. One instance for the
/// whole file: FlutterBluePlus subscribes to the platform streams only once.
final class _FakeBle extends FlutterBluePlusPlatform {
  final _adapter = StreamController<BmBluetoothAdapterState>.broadcast();
  final _turnOn = StreamController<BmTurnOnResponse>.broadcast();
  final _scan = StreamController<BmScanResponse>.broadcast();

  BmAdapterStateEnum adapter = BmAdapterStateEnum.off;
  bool acceptTurnOn = false;
  PlatformException? startScanError;
  List<BmScanAdvertisement> advertisements = [];
  int turnOnCalls = 0;
  int startScanCalls = 0;

  void setAdapter(BmAdapterStateEnum s) {
    adapter = s;
    _adapter.add(BmBluetoothAdapterState(adapterState: s));
  }

  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged => _adapter.stream;
  @override
  Stream<BmTurnOnResponse> get onTurnOnResponse => _turnOn.stream;
  @override
  Stream<BmScanResponse> get onScanResponse => _scan.stream;

  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async => BmBluetoothAdapterState(adapterState: adapter);

  @override
  Future<bool> turnOn(BmTurnOnRequest request) async {
    turnOnCalls++;
    if (adapter == BmAdapterStateEnum.on) return false;
    Future(() {
      _turnOn.add(BmTurnOnResponse(userAccepted: acceptTurnOn));
      if (acceptTurnOn) setAdapter(BmAdapterStateEnum.on);
    });
    return true;
  }

  @override
  Future<bool> startScan(BmScanSettings request) async {
    startScanCalls++;
    final err = startScanError;
    if (err != null) {
      setAdapter(BmAdapterStateEnum.off);
      throw err;
    }
    Future(() {
      _scan.add(
        BmScanResponse(
          advertisements: advertisements,
          success: true,
          errorCode: 0,
          errorString: '',
        ),
      );
    });
    return true;
  }

  @override
  Future<bool> stopScan(BmStopScanRequest request) async => true;
}

BmScanAdvertisement _strap() => BmScanAdvertisement(
  remoteId: const DeviceIdentifier('AA:BB:CC:DD:EE:FF'),
  platformName: 'HRM Strap',
  advName: 'HRM Strap',
  connectable: true,
  txPowerLevel: null,
  appearance: null,
  manufacturerData: const {},
  serviceData: const {},
  serviceUuids: [Guid('0000180d-0000-1000-8000-00805f9b34fb')],
  rssi: -60,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ble = _FakeBle();
  FlutterBluePlusPlatform.instance = ble;

  setUp(() {
    ble
      ..setAdapter(BmAdapterStateEnum.off)
      ..acceptTurnOn = false
      ..startScanError = null
      ..advertisements = []
      ..turnOnCalls = 0
      ..startScanCalls = 0;
    // Grant every runtime permission requested (1 = granted).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (call) async => {
            for (final p in (call.arguments as List).cast<int>()) p: 1,
          },
        );
  });

  Widget screen() => MaterialApp(
    theme: ThemeData(extensions: const [AppColors.dark]),
    home: const DevicePairingScreen(deviceType: DeviceType.heartRate),
  );

  /// Drains the plugin's async hops. The fake's stream controllers live in
  /// the root zone, so some events only flush on real async turns — hence
  /// interleaving a real micro-delay with each fake-clock pump.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// Lets the scan run out its 8 s window.
  Future<void> finishScan(WidgetTester t) async {
    await t.pump(const Duration(seconds: 9));
    await settle(t);
  }

  testWidgets('Bluetooth off + turn-on declined: off state, no scan', (
    t,
  ) async {
    await t.pumpWidget(screen());
    await settle(t);

    expect(ble.turnOnCalls, 1);
    expect(ble.startScanCalls, 0);
    expect(find.text('Bluetooth is off'), findsOneWidget);
    expect(find.text('Turn on Bluetooth'), findsOneWidget);
    expect(find.text('Scan again'), findsNothing);
  });

  testWidgets('retry after accepting turn-on scans normally', (t) async {
    await t.pumpWidget(screen());
    await settle(t);
    expect(find.text('Bluetooth is off'), findsOneWidget);

    ble.acceptTurnOn = true;
    await t.tap(find.text('Turn on Bluetooth'));
    await settle(t);

    expect(ble.turnOnCalls, 2);
    expect(ble.startScanCalls, 1);
    expect(find.text('Bluetooth is off'), findsNothing);

    await finishScan(t);
    expect(find.textContaining('No devices found nearby'), findsOneWidget);
    expect(find.text('Scan again'), findsOneWidget);
  });

  testWidgets('native "Bluetooth must be turned on" from startScan shows '
      'off state and stops the spinner', (t) async {
    ble
      ..setAdapter(BmAdapterStateEnum.on)
      ..startScanError = PlatformException(
        code: 'startScan',
        message: 'Bluetooth must be turned on',
      );

    await t.pumpWidget(screen());
    await settle(t);

    expect(t.takeException(), isNull);
    expect(ble.startScanCalls, 1);
    expect(find.text('Bluetooth is off'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('Connect with Bluetooth turned off after scanning shows off '
      'state instead of connecting', (t) async {
    ble
      ..setAdapter(BmAdapterStateEnum.on)
      ..advertisements = [_strap()];

    await t.pumpWidget(screen());
    await settle(t);
    await finishScan(t);
    expect(find.text('HRM Strap'), findsOneWidget);

    ble.setAdapter(BmAdapterStateEnum.off);
    await settle(t);
    await t.tap(find.text('Connect'));
    await settle(t);

    expect(find.text('Bluetooth is off'), findsOneWidget);
  });
}
