// Opens one of the signed-in athlete's own runs in Activity detail, found by
// its cloud `runs.id` — what cheers, comments and pushes carry.
library;

import 'package:flutter/material.dart';

import '../models/activity_telemetry.dart';
import '../services/athlete_pace_zones.dart';
import '../services/athlete_physiology.dart';
import '../services/best_efforts_service.dart';
import '../utils/database_service.dart';
import 'activity_detail_screen.dart';

/// Pushes Activity detail for the local copy of cloud run [cloudRunId].
/// Returns false (and shows a message) when this phone doesn't have it.
Future<bool> openOwnRunByCloudId(
  BuildContext context,
  int cloudRunId, {
  NavigatorState? navigator,
  ScaffoldMessengerState? messenger,
}) async {
  final nav = navigator ?? Navigator.of(context);
  final snack = messenger ?? ScaffoldMessenger.maybeOf(context);
  final record = await DatabaseService.instance.getRunByCloudId(cloudRunId);
  if (record == null) {
    snack
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text("This run isn't on this phone.")),
      );
    return false;
  }
  final maxHr = await AthletePhysiology.instance.resolveMaxHr();
  final paceZones = await AthletePaceZones.instance.resolve();
  final efforts = record.id == null
      ? const <RunBestEffort>[]
      : await DatabaseService.instance.getRunBestEfforts(record.id.toString());
  if (!nav.mounted) return false;
  nav.push(
    MaterialPageRoute(
      builder: (_) => ActivityDetailScreen(
        activity: ActivityDetail.fromRunRecord(
          record,
          runnerName: 'You',
          maxHr: maxHr,
          paceZoneConfig: paceZones,
          bestEfforts: efforts,
        ),
        onEdited: record.id == null ? null : () {},
      ),
    ),
  );
  return true;
}
