// lib/widgets/glass_header_actions.dart
//
// Header (AppBar) action buttons on liquid glass — the same blurred
// GlassSurface as the bottom nav. Following the Liquid Glass toolbar pattern,
// related single-action buttons share ONE capsule (hairline divider between
// them); a lone action gets its own circle. Use as the only AppBar action.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';
import 'glass_surface.dart';

class GlassHeaderAction {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Key? key;

  /// Unread count shown as a dot badge on the icon; 0 = no badge.
  final int badgeCount;

  const GlassHeaderAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.key,
    this.badgeCount = 0,
  });
}

class GlassHeaderActions extends StatelessWidget {
  final List<GlassHeaderAction> actions;

  const GlassHeaderActions({super.key, required this.actions});

  static const double height = 40;
  static const double _slotWidth = 44;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final single = actions.length == 1;
    return Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Center(
        child: GlassSurface(
          borderRadius: BorderRadius.circular(height / 2),
          child: SizedBox(
            height: height,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0)
                    Container(width: 1, height: 18, color: c.glassBorder),
                  _slot(c, actions[i], width: single ? height : _slotWidth),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _slot(AppColors c, GlassHeaderAction a, {required double width}) {
    final label = a.badgeCount > 0
        ? '${a.tooltip}, ${a.badgeCount} new'
        : a.tooltip;
    return Tooltip(
      message: a.tooltip,
      child: Semantics(
        button: true,
        label: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: a.key,
            customBorder: const StadiumBorder(),
            onTap: () {
              HapticFeedback.lightImpact();
              a.onPressed();
            },
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(a.icon, size: 20, color: c.textPrimary),
                  if (a.badgeCount > 0)
                    Positioned(
                      // Top-right of the 20px icon.
                      top: height / 2 - 12,
                      right: width / 2 - 12,
                      child: Container(
                        key: const Key('header-action-badge'),
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: c.danger,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
