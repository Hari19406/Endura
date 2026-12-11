// lib/widgets/week_nav_arrow.dart
//
// The ‹ / › arrow that steps the You → Stats week card back and forward.
// Always a full 48×48 tap target (Material minimum) even though the chevron
// itself is 20px, so the arrows stay easy to hit next to the date label.

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../theme/app_colors.dart';

class WeekNavArrow extends StatelessWidget {
  /// Minimum tap target, in logical pixels.
  static const double tapTarget = 48;

  final bool forward;

  /// Null disables the arrow (e.g. "next" while already on the current week).
  final VoidCallback? onPressed;

  const WeekNavArrow({super.key, required this.forward, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return IconButton(
      icon: Icon(
        forward
            ? PhosphorIconsRegular.caretRight
            : PhosphorIconsRegular.caretLeft,
        size: 20,
        color: onPressed == null ? c.textFaint : c.textTertiary,
      ),
      tooltip: forward ? 'Next week' : 'Previous week',
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(
        minWidth: tapTarget,
        minHeight: tapTarget,
      ),
    );
  }
}
