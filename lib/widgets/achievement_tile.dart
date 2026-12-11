import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_colors.dart';
import '../engines/achievement_engine.dart' as achieve;
import '../utils/unit_utils.dart';

/// Shared achievement card used by both the You-screen Milestones preview
/// and the full Milestones list screen, so the two always render identically.
/// Distances and paces in the text follow the km / mi setting.
class AchievementTile extends StatelessWidget {
  final achieve.Achievement achievement;
  final EdgeInsets margin;

  /// On the Milestones page itself (a lifted card) rather than inside another
  /// card (a darker inset).
  final bool onPage;

  const AchievementTile({
    super.key,
    required this.achievement,
    this.margin = EdgeInsets.zero,
    this.onPage = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ValueListenableBuilder<bool>(
      valueListenable: UnitUtils.useMilesNotifier,
      builder: (context, miles, _) {
        final description = localizeAchievementText(
          achievement.description,
          miles,
        );
        final date = formatAchievementDate(achievement.unlockedAt);
        final tier = tierLabel(achievement.tier);
        return Semantics(
          container: true,
          label: '${achievement.title}, $tier. $description $date',
          excludeSemantics: true,
          child: Container(
            margin: margin,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: onPage ? c.surface : c.background,
              border: Border.all(color: onPage ? c.border : c.divider),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        achievement.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    tierBadge(context, achievement.tier),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12,
                    color: c.textSecondary,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  date,
                  style: TextStyle(
                    fontSize: 11,
                    color: c.textTertiary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

String tierLabel(int tier) => switch (tier) {
  2 => 'Silver',
  3 => 'Gold',
  4 => 'Platinum',
  _ => 'Bronze',
};

/// "50 km" → "31 mi", "10+ km" → "6.2+ mi", "5:00 /km" → "8:03 /mi" when
/// [useMiles]; otherwise the text as written.
String localizeAchievementText(String text, bool useMiles) {
  if (!useMiles) return text;
  String miles(double km) {
    final mi = km * 0.621371;
    return mi < 10 ? mi.toStringAsFixed(1) : mi.round().toString();
  }

  return text
      .replaceAllMapped(RegExp(r'(\d+):(\d\d) /km'), (m) {
        final secs = (int.parse(m[1]!) * 60 + int.parse(m[2]!)) * 1.609344;
        final r = secs.round();
        return '${r ~/ 60}:${(r % 60).toString().padLeft(2, '0')} /mi';
      })
      .replaceAllMapped(
        RegExp(r'(\d+(?:\.\d+)?)(\+?) km\b'),
        (m) => '${miles(double.parse(m[1]!))}${m[2]} mi',
      );
}

// Tier medal hues (bronze/silver/gold/platinum) — fixed data-viz colours with
// no matching semantic token; (background, text) pairs.
const _kBronze = (Color(0xFFF0997B), Color(0xFF4A1B0C));
const _kSilver = (Color(0xFFD3D1C7), Color(0xFF444441));
const _kGold = (Color(0xFFFAC775), Color(0xFF412402));
const _kPlatinum = (Color(0xFFCECBF6), Color(0xFF26215C));

Widget tierBadge(BuildContext context, int tier) {
  final c = context.colors;
  final (Color bg, Color text, String label) = switch (tier) {
    1 => (_kBronze.$1, _kBronze.$2, 'Bronze'),
    2 => (_kSilver.$1, _kSilver.$2, 'Silver'),
    3 => (_kGold.$1, _kGold.$2, 'Gold'),
    4 => (_kPlatinum.$1, _kPlatinum.$2, 'Platinum'),
    _ => (c.border, c.textSecondary, 'Bronze'),
  };
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: text,
        letterSpacing: 0.3,
      ),
    ),
  );
}

/// "Earned today / yesterday / N days ago" by calendar day (last night's run
/// is "yesterday" this morning), then the phone's own date format.
String formatAchievementDate(DateTime date, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(date.year, date.month, date.day)).inDays;
  if (days <= 0) return 'Earned today';
  if (days == 1) return 'Earned yesterday';
  if (days < 30) return 'Earned $days days ago';
  return 'Earned ${DateFormat.yMMMd().format(date)}';
}

/// Sorts achievements the same way everywhere they're listed: highest tier
/// first, then most recently unlocked.
List<achieve.Achievement> sortAchievements(
  List<achieve.Achievement> achievements,
) {
  final sorted = List<achieve.Achievement>.from(achievements);
  sorted.sort((a, b) {
    final tierCompare = b.tier.compareTo(a.tier);
    if (tierCompare != 0) return tierCompare;
    return b.unlockedAt.compareTo(a.unlockedAt);
  });
  return sorted;
}
