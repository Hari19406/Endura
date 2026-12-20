// lib/widgets/week_report_card.dart
//
// Home's Sunday and Monday card that opens the earned-week screen.

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../services/week_report_service.dart';
import '../theme/app_colors.dart';
import 'glass_card.dart';

class WeekReportCard extends StatelessWidget {
  final WeekReport report;
  final VoidCallback onTap;

  const WeekReportCard({super.key, required this.report, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final earned = report.earned;
    return Semantics(
      button: true,
      label: '${report.cardTitle}. Tap to see it',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          decoration: glassCardDecoration(c),
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(8),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: earned ? c.heroGradient : null,
                  border: earned
                      ? null
                      : Border.all(color: c.heroGradientStart, width: 2.5),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    earned
                        ? '${report.streakWeeks}'
                        : '${report.ringDone}/${report.ringGoal}',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: earned ? Colors.white : c.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      report.cardTitle,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    Text(
                      'Tap to see it',
                      style: TextStyle(fontSize: 13, color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              Icon(
                PhosphorIconsRegular.caretRight,
                size: 18,
                color: c.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
