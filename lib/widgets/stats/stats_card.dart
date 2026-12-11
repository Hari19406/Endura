// lib/widgets/stats/stats_card.dart
//
// Shared pieces for the You → Stats cards: the card shell (10px radius, 1px
// hairline, 20px padding, no shadow), the section header (tracked caps label
// + optional link), and [StatsPalette] — the Stats-local chart / label
// colours.
//
// [StatsPalette] exists because two shared light-theme tokens fall short on
// these dense analytics cards: `chartAccent` (#00E5CC) is 1.6:1 on white and
// `textTertiary` (#999999) is 2.85:1. Rather than change the global tokens,
// Stats swaps in darker values in light mode only (approved 2026-10-11).
// Dark mode uses the existing tokens unchanged.

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../theme/app_colors.dart';
import '../glass_card.dart';

class StatsPalette {
  /// Current / selected bucket, line series and PR dots.
  final Color chart;

  /// Historical (non-selected) bars — still ≥3:1 against the card.
  final Color chartPast;

  /// Heart-rate series.
  final Color hr;

  /// Section labels, captions, chart axes and record dates.
  final Color label;

  const StatsPalette({
    required this.chart,
    required this.chartPast,
    required this.hr,
    required this.label,
  });

  /// Light-mode chart teal: 4.3:1 on white (chartAccent is 1.6:1).
  static const Color lightChart = Color(0xFF00897B);

  /// [lightChart] at 80% on white, pre-blended: 3.3:1 on white.
  static const Color lightChartPast = Color(0xFF33A195);

  /// Light-mode Stats label grey: 4.9:1 on white, 4.7:1 on #FAFAFA tiles.
  static const Color lightLabel = Color(0xFF707070);

  static StatsPalette resolve(AppColors c, Brightness brightness) =>
      brightness == Brightness.light
      ? StatsPalette(
          chart: lightChart,
          chartPast: lightChartPast,
          hr: c.hrAccent,
          label: lightLabel,
        )
      : StatsPalette(
          chart: c.chartAccent,
          chartPast: c.chartAccent.withValues(alpha: 0.45),
          hr: c.hrAccent,
          label: c.textTertiary,
        );

  static StatsPalette of(BuildContext context) =>
      resolve(context.colors, Theme.of(context).brightness);
}

class StatsCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const StatsCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      decoration: glassCardDecoration(c),
      padding: padding,
      child: child,
    );
  }
}

/// Tracked caps label, e.g. "RECORDS".
class StatsSectionLabel extends StatelessWidget {
  final String text;
  const StatsSectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: StatsPalette.of(context).label,
      letterSpacing: 1.2,
    ),
  );
}

/// "See all ›"-style link with a ≥44px tall tap area.
class StatsLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const StatsLink({super.key, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.textSecondary,
                  ),
                ),
              ),
              Icon(
                PhosphorIconsRegular.caretRight,
                size: 16,
                color: c.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section label on the left, optional trailing widget (link / control) on
/// the right. Fixed 44px tall so headers line up across cards.
class StatsCardHeader extends StatelessWidget {
  final String label;
  final Widget? trailing;

  const StatsCardHeader(this.label, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    // At large text the trailing link may need to shrink (and wrap) to leave
    // the label some room; at normal sizes it keeps its natural width.
    final big = MediaQuery.textScalerOf(context).scale(12) > 16;
    return ConstrainedBox(
      // 44 at normal text; grows instead of clipping at large text.
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          Expanded(child: StatsSectionLabel(label)),
          if (trailing != null) (big ? Flexible(child: trailing!) : trailing!),
        ],
      ),
    );
  }
}

/// Pill used for chips (Best Effort distances, weather views): ≥44px tall
/// tap area around a 30px visual chip. Selected = chart border + 8% tint.
class StatsChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const StatsChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? p.chart.withValues(alpha: 0.08) : null,
              border: Border.all(color: selected ? p.chart : c.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c.textPrimary : p.label,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Horizontally scrolling chip row, clipped to the card's content area.
///
/// Clipped, not [Clip.none]: [StatsCard] doesn't clip its children, so
/// unclipped chips scrolled out of view painted past the card and across the
/// screen (Best Effort's 400m … Half Marathon row).
class StatsChipRow extends StatelessWidget {
  final List<Widget> chips;
  const StatsChipRow({super.key, required this.chips});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    clipBehavior: Clip.hardEdge,
    child: Row(
      children: [
        for (var i = 0; i < chips.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          chips[i],
        ],
      ],
    ),
  );
}
