// lib/widgets/map_attribution.dart
//
// The map credit shown on every map: "© OpenStreetMap" (mapAttributionText,
// the single source for all maps). Place it as the last
// child of a FlutterMap; it sits in the bottom-right corner, on a translucent
// theme surface so it stays legible on both the dark and light map styles.

import 'package:flutter/material.dart';

import '../config/map_config.dart';
import '../theme/app_colors.dart';

class MapAttribution extends StatelessWidget {
  /// Lifts the credit above overlaid chrome (the floating nav on Record).
  final double bottomInset;

  const MapAttribution({super.key, this.bottomInset = 0});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Drawn here rather than with flutter_map's SimpleAttributionWidget,
    // which prefixes its own "flutter_map | ©" — the credit read
    // "flutter_map | © © OpenStreetMap" and covered a third of small maps.
    final credit = Align(
      key: const Key('map-attribution'),
      alignment: Alignment.bottomRight,
      child: Container(
        margin: const EdgeInsets.all(6),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(
          color: c.surface.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          mapAttributionText,
          // Fixed size: a large system text scale would otherwise blow the
          // credit up over the route.
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontSize: 11, color: c.textSecondary),
        ),
      ),
    );
    if (bottomInset <= 0) return credit;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: credit,
    );
  }
}
