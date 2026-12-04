import 'package:purchases_flutter/purchases_flutter.dart';

/// The package's free introductory offer, or null when it has none (or the
/// intro offer is a paid discount rather than a free trial).
IntroductoryPrice? freeTrialOf(Package? pkg) {
  final intro = pkg?.storeProduct.introductoryPrice;
  if (intro == null || intro.price > 0) return null;
  return intro;
}

/// Best-effort trial length in days. Prefers RevenueCat's structured
/// period fields; falls back to parsing the ISO 8601 duration string
/// ("P14D", "P2W", "P1M"). Returns null when neither yields a sane
/// positive number — callers then show a generic "free trial" string.
int? trialDaysOf(IntroductoryPrice intro) {
  final n = intro.periodNumberOfUnits;
  if (n > 0) {
    switch (intro.periodUnit) {
      case PeriodUnit.day:
        return n;
      case PeriodUnit.week:
        return n * 7;
      case PeriodUnit.month:
        return n * 30;
      case PeriodUnit.year:
        return n * 365;
      default:
        break;
    }
  }
  return trialDaysFromIso(intro.period);
}

/// Parse an ISO 8601 duration like "P14D" / "P2W" / "P1M" into a day count.
int? trialDaysFromIso(String? period) {
  if (period == null || period.isEmpty) return null;
  final m = RegExp(
    r'^P(?:(\d+)Y)?(?:(\d+)M)?(?:(\d+)W)?(?:(\d+)D)?$',
  ).firstMatch(period.trim());
  if (m == null) return null;
  final years = int.tryParse(m.group(1) ?? '') ?? 0;
  final months = int.tryParse(m.group(2) ?? '') ?? 0;
  final weeks = int.tryParse(m.group(3) ?? '') ?? 0;
  final days = int.tryParse(m.group(4) ?? '') ?? 0;
  final total = years * 365 + months * 30 + weeks * 7 + days;
  return total > 0 ? total : null;
}
