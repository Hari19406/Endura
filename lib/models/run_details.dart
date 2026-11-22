// lib/models/run_details.dart
//
// The athlete-editable part of a saved run — everything the Edit Activity
// screen changes in one save. Written to SQLite by
// DatabaseService.updateRunDetails and to Supabase by
// CloudSyncService.pushRunDetails.

import 'run_visibility.dart';

class RunDetails {
  /// Null = no custom name (readers fall back to the workout-type label).
  final String? title;
  final String? description;

  /// The athlete's own notes; never shown to anyone else.
  final String? privateNotes;

  /// 1–10, null = not rated.
  final int? rpe;
  final String workoutType;
  final RunVisibility visibility;
  final bool hideFromFeed;

  const RunDetails({
    this.title,
    this.description,
    this.privateNotes,
    this.rpe,
    required this.workoutType,
    this.visibility = RunVisibility.everyone,
    this.hideFromFeed = false,
  });

  bool get isRace => workoutType == 'race';

  /// Blank text becomes null so an emptied field clears the stored value.
  static String? clean(String? text) {
    final t = text?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  /// The `runs` columns shared by SQLite and Supabase (SQLite stores
  /// [hideFromFeed] as 0/1; Supabase takes the bool — see [toCloudRow]).
  Map<String, Object?> toLocalRow() => {
    'title': title,
    'description': description,
    'private_notes': privateNotes,
    'rpe': rpe,
    'workout_type': workoutType,
    'visibility': visibility.dbValue,
    'hide_from_feed': hideFromFeed ? 1 : 0,
  };

  /// The public `runs` row fields. [privateNotes] are left out on purpose:
  /// `runs` is readable by the athlete's viewers.
  Map<String, Object?> toCloudRow() => {
    'title': title,
    'description': description,
    'rpe': rpe,
    'workout_type': workoutType,
    'visibility': visibility.dbValue,
    'hide_from_feed': hideFromFeed,
  };

  @override
  bool operator ==(Object other) =>
      other is RunDetails &&
      other.title == title &&
      other.description == description &&
      other.privateNotes == privateNotes &&
      other.rpe == rpe &&
      other.workoutType == workoutType &&
      other.visibility == visibility &&
      other.hideFromFeed == hideFromFeed;

  @override
  int get hashCode => Object.hash(
    title,
    description,
    privateNotes,
    rpe,
    workoutType,
    visibility,
    hideFromFeed,
  );
}
