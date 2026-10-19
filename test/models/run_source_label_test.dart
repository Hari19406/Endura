/// The activity header's source chip: "Endura Tracker" for live runs, the
/// writing app for watch imports — from both local runs and Feed rows.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/activity_telemetry.dart';
import 'package:run_app/models/feed_run.dart';
import 'package:run_app/models/run_source.dart';
import 'package:run_app/utils/database_service.dart';

RunRecord _record({String? source, String? sourceApp}) => RunRecord(
  id: 1,
  distanceKm: 5,
  averagePace: '5:00',
  durationSeconds: 1500,
  date: DateTime(2026, 10, 18, 7),
  routePolyline: '',
  source: source,
  sourceApp: sourceApp,
);

Map<String, dynamic> _row({String? source, String? sourceApp}) => {
  'id': 42,
  'user_id': 'athlete-1',
  'distance_km': 5.0,
  'average_pace': '5:00',
  'duration_seconds': 1500,
  'date': '2026-10-18T06:00:00.000Z',
  'source': ?source,
  'source_app': ?sourceApp,
};

void main() {
  group('RunSource.label', () {
    test('live runs read Endura Tracker', () {
      expect(RunSource.label(source: null), 'Endura Tracker');
      // A stray app name without an import source is still a live run.
      expect(
        RunSource.label(source: null, sourceApp: 'Garmin Connect'),
        'Endura Tracker',
      );
    });

    test('imports read the writing app, else the platform store', () {
      expect(
        RunSource.label(
          source: RunSource.healthConnect,
          sourceApp: 'Garmin Connect',
        ),
        'Garmin Connect',
      );
      expect(
        RunSource.label(source: RunSource.healthConnect, sourceApp: '  '),
        'Health Connect',
      );
      expect(RunSource.label(source: RunSource.appleHealth), 'Apple Health');
    });
  });

  test('local activity detail carries the import source', () {
    expect(
      ActivityDetail.fromRunRecord(_record(), runnerName: 'You').source,
      'Endura Tracker',
    );
    expect(
      ActivityDetail.fromRunRecord(
        _record(source: RunSource.healthConnect, sourceApp: 'Garmin Connect'),
        runnerName: 'You',
      ).source,
      'Garmin Connect',
    );
  });

  test('feed rows carry the import source; old rows stay Endura', () {
    expect(FeedRun.fromRows(_row(), null).source, 'Endura Tracker');
    final imported = FeedRun.fromRows(
      _row(source: RunSource.appleHealth, sourceApp: 'Apple Watch'),
      null,
    );
    expect(imported.source, 'Apple Watch');
    expect(ActivityDetail.fromFeedRun(imported).source, 'Apple Watch');
  });
}
