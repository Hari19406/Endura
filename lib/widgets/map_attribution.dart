// lib/widgets/map_attribution.dart
//
// The map credit shown on every map: "© OpenStreetMap" (mapAttributionText,
// the single source for all maps). Place it as the last
// child of a FlutterMap; it sits in the bottom-right corner, on a translucent
// theme surface so it stays legible on both the dark and light map styles.

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../config/map_config.dart';
import '../theme/app_colors.dart';

class MapAttribution extends StatelessWidget {
  const MapAttribution({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SimpleAttributionWidget(
      key: const Key('map-attribution'),
      backgroundColor: c.surface.withValues(alpha: 0.8),
      source: Text(
        mapAttributionText,
        style: TextStyle(fontSize: 10, color: c.textSecondary),
      ),
    );
  }
}
