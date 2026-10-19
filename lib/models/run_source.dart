// lib/models/run_source.dart

/// Values stored in `runs.source`. A null source means the run was recorded
/// live by Endura on the phone.
abstract final class RunSource {
  static const healthConnect = 'health_connect';
  static const appleHealth = 'apple_health';

  /// True for runs that came in from another app rather than Endura's own
  /// recorder.
  static bool isImported(String? source) => source != null;

  /// Label for the activity header's source chip: "Endura Tracker" for runs
  /// recorded live, else the app that wrote the import ("Garmin Connect"),
  /// falling back to the platform store when that app is unknown.
  static String label({required String? source, String? sourceApp}) {
    if (!isImported(source)) return liveLabel;
    final app = sourceApp?.trim();
    if (app != null && app.isNotEmpty) return app;
    return switch (source) {
      appleHealth => 'Apple Health',
      _ => 'Health Connect',
    };
  }

  static const liveLabel = 'Endura Tracker';
}
