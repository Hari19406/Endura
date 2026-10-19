// lib/services/run_ingestion_service.dart

import 'package:flutter/foundation.dart';

import '../utils/database_service.dart';
import 'best_efforts_service.dart';
import 'cloud_sync_service.dart';
import 'profile_service.dart';
import 'shoe_service.dart';

/// The one path every finished run takes into Endura, whether it was recorded
/// live on the phone or imported from a watch: store it, sync it, extract best
/// efforts, accrue shoe mileage and refresh the public profile aggregates.
///
/// Every side effect after the insert is best-effort and never throws, so a
/// flaky network or a bad track can't lose the run itself.
///
/// Plan-day linking stays with the caller: it needs the live session's
/// scheduled-workout context, which imports don't have.
class RunIngestionService {
  RunIngestionService._();
  static final RunIngestionService instance = RunIngestionService._();

  /// Saves [run] and runs the post-save side effects. Returns the new local
  /// row id, or a value <= 0 when the insert failed (the run-level effects
  /// are then skipped).
  Future<int> ingest(RunRecord run) async {
    final insertedId = await DatabaseService.instance.insertRun(run);
    CloudSyncService.instance.syncPendingRuns().then(
      (r) => debugPrint('Sync: $r'),
    );

    // Best Efforts — rolling-window PR extraction via the canonical
    // BestEffortsService.analyzeRun (the same function the historical rebuild
    // uses), off the run's track samples plus its true totals.
    if (insertedId > 0) {
      try {
        final results = BestEffortsService.analyzeRun(
          run.trackSamples,
          finalDistanceMeters: run.distanceKm * 1000,
          finalSeconds: run.durationSeconds.toDouble(),
        );
        await DatabaseService.instance.insertBestEffortsForRun(
          insertedId.toString(),
          results,
          recordedAt: run.date,
        );
      } catch (e) {
        debugPrint('[run ingest] best-efforts calc skipped: $e');
      }
    }

    // Social/offline-first side effects: accrue mileage on the run's shoe and
    // refresh the denormalized run aggregates on the public profile.
    try {
      if (insertedId > 0) {
        await ShoeService.instance.addDistanceMeters(
          run.shoeId,
          run.distanceKm * 1000,
        );
      }
      final allRuns = await DatabaseService.instance.getAllRuns();
      await ProfileService.instance.pushRunAggregates(allRuns);
    } catch (e) {
      debugPrint('[run ingest] shoe/aggregate update skipped: $e');
    }

    return insertedId;
  }
}
