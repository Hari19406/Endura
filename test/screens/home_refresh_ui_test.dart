/// Regression: pulling to refresh the Coach tab replaced the whole dashboard
/// (including the RefreshIndicator itself) with a full-screen spinner until
/// every cloud step finished or timed out. The full-screen spinner is now for
/// the initial load only; a refresh keeps the dashboard visible under the
/// pull-to-refresh indicator.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/home_screen.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Local database stand-in on sqflite's platform channel: fails instantly
/// (the dashboard renders its empty state) until [_dbHang] is set, then never
/// answers — like a slow device — so a refresh stays in flight across frames.
bool _dbHang = false;

void _mockSqfliteChannel() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'), (
        call,
      ) {
        if (_dbHang) return Completer<Object?>().future;
        throw PlatformException(code: 'no_db', message: 'no local database');
      });
}

/// The dashboard's first-load state: placeholder shapes of the workout card
/// and week strip (was a bare centred spinner).
final _fullScreenSpinner = find.byKey(const Key('home-loading-skeleton'));

Future<void> _settleLoad(WidgetTester t) async {
  // Cloud steps run against their 8 s timeouts (no backend in tests).
  for (var i = 0; i < 120; i++) {
    await t.pump(const Duration(milliseconds: 500));
    if (find.byType(RefreshIndicator).evaluate().isNotEmpty) return;
  }
}

void main() {
  setUpAll(() async {
    databaseFactory = databaseFactorySqflitePlugin;
    SharedPreferences.setMockInitialValues({});
    // A dummy, never-contacted project: the test binding answers every HTTP
    // request with a 400, so cloud steps fail fast like an offline device.
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });

  testWidgets('initial load shows the full-screen spinner, then the '
      'dashboard', (t) async {
    _dbHang = false;
    _mockSqfliteChannel();
    await t.pumpWidget(
      MaterialApp(theme: AppTheme.dark, home: const HomeScreen()),
    );
    // First frame: the initial load is in progress.
    expect(_fullScreenSpinner, findsOneWidget);
    expect(find.byType(RefreshIndicator), findsNothing);

    await _settleLoad(t);
    expect(_fullScreenSpinner, findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
  });

  testWidgets('pull to refresh keeps the dashboard visible for the whole '
      'refresh — no full-screen spinner', (t) async {
    await t.pumpWidget(
      MaterialApp(theme: AppTheme.dark, home: const HomeScreen()),
    );
    _dbHang = false;
    _mockSqfliteChannel();
    await _settleLoad(t);
    expect(find.byType(RefreshIndicator), findsOneWidget);

    // From here every local read hangs, so the refresh stays in flight.
    _dbHang = true;
    await t.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, 400),
      1000,
    );
    // Walk the refresh frame by frame: the dashboard (and its indicator)
    // must stay mounted throughout; the old code swapped it out on the very
    // first frame.
    var sawRefreshSpinner = false;
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 50));
      expect(_fullScreenSpinner, findsNothing, reason: 'frame $i');
      expect(find.byType(RefreshIndicator), findsOneWidget, reason: 'frame $i');
      if (find.byType(RefreshProgressIndicator).evaluate().isNotEmpty) {
        sawRefreshSpinner = true;
      }
    }
    expect(sawRefreshSpinner, isTrue);
  });

  testWidgets('a failing first load stays on the loading screen, says '
      '"Still loading" at 8 s, and shows the error only at 15 s', (t) async {
    _dbHang = false;
    _mockSqfliteChannel();
    await t.pumpWidget(
      MaterialApp(theme: AppTheme.dark, home: const HomeScreen()),
    );
    final stillLoading = find.byKey(const Key('home-still-loading'));
    final error = find.byKey(const Key('home-load-error'));

    // Fails fast, but retries quietly: no error card yet.
    await t.pump(const Duration(seconds: 5));
    expect(_fullScreenSpinner, findsOneWidget);
    expect(stillLoading, findsNothing);
    expect(error, findsNothing);

    await t.pump(const Duration(seconds: 4)); // 9 s
    expect(_fullScreenSpinner, findsOneWidget);
    expect(stillLoading, findsOneWidget);
    expect(error, findsNothing);

    for (var i = 0; i < 16; i++) {
      await t.pump(const Duration(milliseconds: 500)); // to 17 s
    }
    expect(_fullScreenSpinner, findsNothing);
    expect(error, findsOneWidget);
  });

  testWidgets('a hung first load gives up at 15 s with the error card', (
    t,
  ) async {
    _dbHang = true;
    _mockSqfliteChannel();
    await t.pumpWidget(
      MaterialApp(theme: AppTheme.dark, home: const HomeScreen()),
    );
    await t.pump(const Duration(seconds: 14));
    expect(_fullScreenSpinner, findsOneWidget);
    expect(find.byKey(const Key('home-load-error')), findsNothing);

    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(_fullScreenSpinner, findsNothing);
    expect(find.byKey(const Key('home-load-error')), findsOneWidget);
    _dbHang = false;
  });
}
