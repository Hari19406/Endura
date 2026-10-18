/// First-timer fitness intake. Someone training for their first 5K / 10K /
/// half / marathon has no race time at that distance, so instead of a time
/// wheel they say how long they can run without stopping today. Each answer
/// maps to a conservative, always-provisional VDOT that the weekly progression
/// eval then corrects from their real runs.
///
/// Keys are persisted (`run_capability` pref), so never rename them.
enum RunCapability {
  under10(
    'under_10',
    'Under 10 minutes',
    'Still building up to continuous running',
    30,
  ),
  tenTo20('10_20', '10–20 minutes', 'Short continuous runs feel doable', 30),
  twentyTo40(
    '20_40',
    '20–40 minutes',
    'Comfortable with a steady half hour',
    32,
  ),
  fortyPlus(
    '40_plus',
    '40+ minutes',
    "Long easy runs are fine — I've maybe run the distance casually",
    34,
  );

  final String key;
  final String label;
  final String sub;

  /// Starting VDOT. 30 is the engine's floor (`clamp(30, 85)`), so the two
  /// lowest answers share it.
  final int vdot;

  const RunCapability(this.key, this.label, this.sub, this.vdot);

  static RunCapability? fromKey(String? key) {
    for (final c in values) {
      if (c.key == key) return c;
    }
    return null;
  }

  /// Short receipt/welcome phrasing: "Runs 10–20 min nonstop".
  String get summary => switch (this) {
    RunCapability.under10 => 'Runs under 10 min nonstop',
    RunCapability.tenTo20 => 'Runs 10–20 min nonstop',
    RunCapability.twentyTo40 => 'Runs 20–40 min nonstop',
    RunCapability.fortyPlus => 'Runs 40+ min nonstop',
  };
}

/// Pace-distance keys (OPageBestTime vocab) a first-timer may enter a real
/// time for: only distances shorter than their goal — a first-half runner can
/// have a 5K or 10K time, never a half time. A first-5K runner keeps 5K (a
/// casual parkrun-style 5K is real evidence; there is nothing shorter).
List<String> firstTimerTimeDistances(String goal) => switch (goal) {
  'marathon' => const ['5k', '10k', 'half'],
  'half_marathon' => const ['5k', '10k'],
  '10k' => const ['5k'],
  _ => const ['5k'],
};
