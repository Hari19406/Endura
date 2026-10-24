/// Cloud restore rebuilds a local run with its full telemetry, so a reinstall
/// or new phone brings back every chart — not just the run summary.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/cloud_sync_service.dart';

Map<String, dynamic> _row({Object? telemetry}) => {
  'id': 80,
  'distance_km': 6.15,
  'average_pace': '4:56',
  'duration_seconds': 1823,
  'date': '2026-10-18T13:41:45.001805+00:00',
  'route_polyline': '12.97,80.26;12.98,80.27',
  'workout_type': 'free',
  'elevation_gain': 23.2,
  'splits': [
    {'km': 1, 'seconds': 304, 'elev': 3.9},
    {'km': 2, 'seconds': 294},
  ],
  'run_telemetry': ?telemetry,
};

const _telemetry = {
  'track_samples': [
    {'t': 0, 'd': 0, 'hr': 140, 'alt': 10.0},
    {'t': 15, 'd': 50, 'hr': 142, 'alt': 10.5},
  ],
  'splits': [
    {'km': 1, 'seconds': 304},
    {'km': 2, 'seconds': 294},
    {'km': 3, 'seconds': 275},
  ],
  'avg_heart_rate': 151,
  'peak_heart_rate': 172,
  'avg_cadence': 170,
  'peak_cadence': 180,
  'gap_average_pace': '4:50',
};

void main() {
  test('restores samples, full splits, HR/cadence/GAP from the telemetry', () {
    final r = CloudSyncService.recordFromCloudRow(_row(telemetry: _telemetry));
    expect(r.trackSamples, hasLength(2));
    expect(r.splits, hasLength(3)); // full splits beat the compact feed ones
    expect(r.avgHeartRate, 151);
    expect(r.peakCadence, 180);
    expect(r.gapAveragePace, '4:50');
    expect(r.syncedToCloud, isTrue);
    expect(r.telemetrySynced, isTrue); // never re-uploaded over the cloud copy
  });

  test('accepts the embed as a one-item list too', () {
    final r = CloudSyncService.recordFromCloudRow(
      _row(telemetry: [_telemetry]),
    );
    expect(r.trackSamples, hasLength(2));
    expect(r.avgHeartRate, 151);
  });

  test('without telemetry it still restores the compact splits', () {
    final r = CloudSyncService.recordFromCloudRow(_row());
    expect(r.trackSamples, isEmpty);
    expect(r.splits, hasLength(2));
    expect(r.splits.first['elev'], 3.9);
    expect(r.avgHeartRate, isNull);
  });
}
