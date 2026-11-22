// lib/models/run_visibility.dart
//
// Who can see one run, set on the Edit Activity screen. Stored as
// `runs.visibility` locally and in Supabase, where the runs read policy
// (`public.can_view_run`) enforces it — the app never filters on its own.

enum RunVisibility {
  /// Anyone allowed to see the athlete: every signed-in user for a public
  /// profile, accepted followers for a private one. The default, and how
  /// every run behaved before this setting existed.
  everyone('everyone', 'Everyone'),

  /// Accepted followers only, even when the profile is public.
  followers('followers', 'Followers'),

  /// The athlete alone.
  onlyMe('only_me', 'Only You');

  /// The stored value (`runs.visibility`).
  final String dbValue;
  final String label;

  const RunVisibility(this.dbValue, this.label);

  /// One line under each option in the picker.
  String get description => switch (this) {
    RunVisibility.everyone =>
      'Anyone who can see your profile. Private profiles: your followers.',
    RunVisibility.followers => 'Only people who follow you.',
    RunVisibility.onlyMe => 'Just you. Hidden from your profile and feeds.',
  };

  /// [raw] parsed; anything unknown (null, an older row) reads as [everyone].
  static RunVisibility parse(Object? raw) {
    for (final v in values) {
      if (v.dbValue == raw) return v;
    }
    return RunVisibility.everyone;
  }
}
