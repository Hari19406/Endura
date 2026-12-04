/// MET-based calorie estimate for a run, assuming 70 kg (we don't collect
/// weight yet). Faster paces burn more per hour, since MET scales with speed,
/// not just distance. Returns 0 when the inputs can't give an estimate.
int estimateRunCalories(double distanceKm, int durationSeconds) {
  if (durationSeconds <= 0 || distanceKm <= 0) return 0;
  final speedKmh = distanceKm / (durationSeconds / 3600);
  final met = speedKmh >= 16
      ? 16.0
      : speedKmh >= 14
      ? 14.5
      : speedKmh >= 12
      ? 12.8
      : speedKmh >= 10
      ? 11.0
      : speedKmh >= 8
      ? 9.8
      : 7.0;
  const assumedWeightKg = 70.0;
  return (met * assumedWeightKg * (durationSeconds / 3600)).round();
}
