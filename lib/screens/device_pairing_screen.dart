// lib/screens/device_pairing_screen.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import '../services/ble_heart_rate_service.dart';
import '../services/ble_cadence_service.dart';
import '../services/ble_connection_state.dart';
import '../services/crash_breadcrumbs.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_scaffold.dart';

enum DeviceType { heartRate, cadence }

/// "Strong / Good / Weak" instead of a raw dBm number.
String pairingSignalLabel(int rssi) {
  if (rssi >= -60) return 'Strong signal';
  if (rssi >= -75) return 'Good signal';
  return 'Weak signal. Move closer';
}

class DevicePairingScreen extends StatefulWidget {
  final DeviceType deviceType;
  const DevicePairingScreen({super.key, required this.deviceType});

  @override
  State<DevicePairingScreen> createState() => _DevicePairingScreenState();
}

class _DevicePairingScreenState extends State<DevicePairingScreen> {
  bool _permissionDenied = false;

  /// The system won't ask again: only the app's Settings can allow it.
  bool _permissionBlocked = false;
  bool _bluetoothOff = false;
  bool _scanning = false;
  List<ScanResult> _results = [];
  String? _connectingId;
  BleConnectionState _connectionState = BleConnectionState.disconnected;

  String get _title => widget.deviceType == DeviceType.heartRate
      ? 'Heart rate monitor'
      : 'Running cadence sensor';

  @override
  void initState() {
    super.initState();
    _checkExistingConnection();
    _startScan();
  }

  void _checkExistingConnection() {
    final connected = widget.deviceType == DeviceType.heartRate
        ? BleHeartRateService.instance.lastBpm != null
        : BleCadenceService.instance.lastCadence != null;
    if (connected) {
      setState(() => _connectionState = BleConnectionState.connected);
    }
  }

  Future<void> _startScan() async {
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
    ].request();
    final granted = statuses.values.every((s) => s.isGranted || s.isLimited);
    if (!granted) {
      if (mounted) {
        setState(() {
          _permissionDenied = true;
          _permissionBlocked = statuses.values.any(
            (s) => s.isPermanentlyDenied,
          );
        });
      }
      return;
    }
    if (_permissionDenied && mounted) {
      setState(() {
        _permissionDenied = false;
        _permissionBlocked = false;
      });
    }

    CrashBreadcrumbs.log('ble: scan ${widget.deviceType.name}');
    if (!await _ensureBluetoothOn()) return;
    if (!mounted) return;

    setState(() {
      _bluetoothOff = false;
      _scanning = true;
      _results = [];
    });

    try {
      final results = widget.deviceType == DeviceType.heartRate
          ? await BleHeartRateService.instance.scan()
          : await BleCadenceService.instance.scan();
      if (!mounted) return;
      setState(() {
        _results = results;
        // Bluetooth switched off mid-scan: FBP ends the scan quietly.
        _bluetoothOff = !_adapterOn;
      });
    } on PlatformException catch (e) {
      // Native startScan rejects with this code when the adapter is off
      // (e.g. it went off between the check above and the scan). Anything
      // else is unexpected and still reaches Crashlytics.
      if (e.code != 'startScan' || _adapterOn) rethrow;
      if (mounted) setState(() => _bluetoothOff = true);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  bool get _adapterOn =>
      FlutterBluePlus.adapterStateNow == BluetoothAdapterState.on;

  /// Resolves the adapter state and, if Bluetooth is off, asks Android to turn
  /// it on (system dialog). Shows the Bluetooth-off state and returns false if
  /// it is still not on. iOS has no turn-on API, so it only shows the state.
  Future<bool> _ensureBluetoothOn() async {
    var state = await FlutterBluePlus.adapterState
        .firstWhere((s) => s != BluetoothAdapterState.unknown)
        .timeout(
          const Duration(seconds: 3),
          onTimeout: () => BluetoothAdapterState.unknown,
        );
    if (state == BluetoothAdapterState.off &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      try {
        await FlutterBluePlus.turnOn();
        state = FlutterBluePlus.adapterStateNow;
      } on FlutterBluePlusException catch (e) {
        // User declined the dialog, or the adapter never came on.
        debugPrint('[DevicePairing] turnOn: $e');
      }
    }
    if (state == BluetoothAdapterState.on) return true;
    CrashBreadcrumbs.log('ble: bluetooth ${state.name}');
    if (mounted) setState(() => _bluetoothOff = true);
    return false;
  }

  Future<void> _connect(BluetoothDevice device, String name) async {
    HapticFeedback.mediumImpact();
    CrashBreadcrumbs.log('ble: connect ${widget.deviceType.name}');
    if (!_adapterOn) {
      setState(() => _bluetoothOff = true);
      return;
    }
    setState(() {
      _connectingId = device.remoteId.str;
      _connectionState = BleConnectionState.connecting;
    });
    final ok = widget.deviceType == DeviceType.heartRate
        ? await BleHeartRateService.instance.connect(device)
        : await BleCadenceService.instance.connect(device);
    if (!mounted) return;
    setState(() {
      _connectingId = null;
      _connectionState = ok
          ? BleConnectionState.connected
          : BleConnectionState.disconnected;
    });
    if (!ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              "Couldn't connect to $name. Make sure it's on and close by, "
              'then try again.',
            ),
          ),
        );
    }
  }

  Future<void> _disconnect() async {
    HapticFeedback.lightImpact();
    if (widget.deviceType == DeviceType.heartRate) {
      await BleHeartRateService.instance.forgetDevice();
    } else {
      await BleCadenceService.instance.forgetDevice();
    }
    if (!mounted) return;
    setState(() => _connectionState = BleConnectionState.disconnected);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          _title,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontSize: 18,
          ),
        ),
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Back',
          icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: _permissionDenied
          ? _buildPermissionDenied(c)
          : _bluetoothOff
          ? _buildBluetoothOff(c)
          : SafeArea(
              child: Column(
                children: [
                  if (_connectionState == BleConnectionState.connected)
                    _buildConnectedBanner(c),
                  Expanded(child: _buildScanList(c)),
                ],
              ),
            ),
      floatingActionButton: _permissionDenied || _bluetoothOff
          ? null
          : FloatingActionButton.extended(
              onPressed: _scanning ? null : _startScan,
              backgroundColor: c.accent,
              foregroundColor: c.onAccent,
              icon: _scanning
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.onAccent,
                      ),
                    )
                  : const Icon(PhosphorIconsRegular.arrowClockwise),
              label: Text(_scanning ? 'Scanning…' : 'Scan again'),
            ),
    );
  }

  Widget _buildPermissionDenied(AppColors c) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            PhosphorIconsRegular.bluetoothSlash,
            size: 48,
            color: c.textFaint,
          ),
          const SizedBox(height: 16),
          Text(
            'Bluetooth permission needed',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Endura needs Bluetooth access to find and connect to your device.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: c.textSecondary),
          ),
          const SizedBox(height: 20),
          FilledButton(
            key: const Key('pairing-permission-button'),
            onPressed: _permissionBlocked ? openAppSettings : _startScan,
            child: Text(
              _permissionBlocked ? 'Open Settings' : 'Allow Bluetooth',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBluetoothOff(AppColors c) {
    final canTurnOn =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            PhosphorIconsRegular.bluetoothSlash,
            size: 48,
            color: c.textFaint,
          ),
          const SizedBox(height: 16),
          Text(
            'Bluetooth is off',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            canTurnOn
                ? 'Turn on Bluetooth to find and connect to your device.'
                : 'Turn on Bluetooth in Settings, then try again.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: c.textSecondary),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _startScan,
            child: Text(canTurnOn ? 'Turn on Bluetooth' : 'Try again'),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectedBanner(AppColors c) {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.success),
      ),
      child: Row(
        children: [
          Icon(PhosphorIconsFill.checkCircle, color: c.success, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Connected',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: _disconnect,
            child: Text('Forget', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
  }

  Widget _buildScanList(AppColors c) {
    if (_scanning && _results.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No devices found nearby. Make sure your device is on and in range, then tap Scan again.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: c.textTertiary),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      itemCount: _results.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final r = _results[i];
        final id = r.device.remoteId.str;
        final name = r.device.platformName.isNotEmpty
            ? r.device.platformName
            : (r.advertisementData.advName.isNotEmpty
                  ? r.advertisementData.advName
                  : 'Unknown device');
        final connecting = _connectingId == id;
        return Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.border),
          ),
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      pairingSignalLabel(r.rssi),
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              FilledButton(
                onPressed: connecting ? null : () => _connect(r.device, name),
                child: connecting
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.onAccent,
                        ),
                      )
                    : const Text('Connect'),
              ),
            ],
          ),
        );
      },
    );
  }
}
