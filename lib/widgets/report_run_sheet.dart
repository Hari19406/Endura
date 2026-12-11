import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../services/run_photo_service.dart' show ReportReason;
import '../theme/app_colors.dart';

/// "Report activity" reason picker — shared by the Feed card ⋯ menu and the
/// Activity detail ⋯ menu. Returns the picked reason, or null if dismissed.
Future<ReportReason?> showReportRunSheet(
  BuildContext context, {
  String keyPrefix = 'report-reason',
  String title = 'Report activity',
}) {
  final c = context.colors;
  return showModalBottomSheet<ReportReason>(
    context: context,
    backgroundColor: c.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    isScrollControlled: true,
    builder: (sheetCtx) => SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                "Tell us what's wrong. The athlete won't see who reported it.",
                style: TextStyle(color: c.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 8),
              for (final r in ReportReason.values)
                ListTile(
                  key: Key('$keyPrefix-${r.code}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    r.label,
                    style: TextStyle(color: c.textPrimary, fontSize: 15),
                  ),
                  trailing: Icon(
                    PhosphorIconsRegular.caretRight,
                    color: c.textTertiary,
                    size: 18,
                  ),
                  onTap: () => Navigator.pop(sheetCtx, r),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
