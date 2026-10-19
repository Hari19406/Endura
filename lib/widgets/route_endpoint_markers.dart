// lib/widgets/route_endpoint_markers.dart
//
// Start / finish markers shared by every route map: a solid green dot where
// the run started and a white-ringed circle filled with a black-and-white
// checkerboard (a finish flag) where it ended. Use [routeEndpointMarkers] in a
// FlutterMap MarkerLayer, or [paintRouteFinishMarker] from a CustomPainter
// (offline route trace).

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show Marker;
import 'package:latlong2/latlong.dart' show LatLng;

import '../theme/app_colors.dart';

const double kRouteStartMarkerSize = 14;
const double kRouteFinishMarkerSize = 18;

/// Squares across the finish circle's diameter.
const int _checkerCells = 4;

class RouteStartMarker extends StatelessWidget {
  const RouteStartMarker({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      key: const Key('route-start-marker'),
      decoration: BoxDecoration(
        color: c.success,
        shape: BoxShape.circle,
        border: Border.all(color: c.surface, width: 2),
      ),
    );
  }
}

class RouteFinishMarker extends StatelessWidget {
  const RouteFinishMarker({super.key});

  @override
  Widget build(BuildContext context) => const CustomPaint(
    key: Key('route-finish-marker'),
    painter: _FinishMarkerPainter(),
  );
}

class _FinishMarkerPainter extends CustomPainter {
  const _FinishMarkerPainter();

  @override
  void paint(Canvas canvas, Size size) => paintRouteFinishMarker(
    canvas,
    size.center(Offset.zero),
    size: size.shortestSide,
  );

  @override
  bool shouldRepaint(_FinishMarkerPainter oldDelegate) => false;
}

/// Start + finish markers for [route] (finish last, so it sits on top when a
/// loop ends where it began). Empty for an empty route.
List<Marker> routeEndpointMarkers(List<LatLng> route) {
  if (route.isEmpty) return const [];
  return [
    Marker(
      point: route.first,
      width: kRouteStartMarkerSize,
      height: kRouteStartMarkerSize,
      child: const RouteStartMarker(),
    ),
    Marker(
      point: route.last,
      width: kRouteFinishMarkerSize,
      height: kRouteFinishMarkerSize,
      child: const RouteFinishMarker(),
    ),
  ];
}

/// The finish marker on a canvas: a checkerboard disc inside a white ring.
/// Black/white are fixed (not theme tokens) — it's a finish flag, and the
/// white ring keeps it readable on both the dark and light map styles.
void paintRouteFinishMarker(
  Canvas canvas,
  Offset center, {
  double size = kRouteFinishMarkerSize,
}) {
  const ring = 2.0;
  final outer = size / 2;
  final inner = outer - ring;

  // Faint outline so the white ring still separates from a light map.
  canvas.drawCircle(center, outer, Paint()..color = Colors.black26);
  canvas.drawCircle(center, outer - 0.5, Paint()..color = Colors.white);

  canvas.save();
  canvas.clipPath(
    Path()..addOval(Rect.fromCircle(center: center, radius: inner)),
  );
  final cell = inner * 2 / _checkerCells;
  final origin = center - Offset(inner, inner);
  final black = Paint()..color = Colors.black;
  canvas.drawCircle(center, inner, Paint()..color = Colors.white);
  for (var row = 0; row < _checkerCells; row++) {
    for (var col = 0; col < _checkerCells; col++) {
      if ((row + col).isEven) continue;
      canvas.drawRect(
        Rect.fromLTWH(
          origin.dx + col * cell,
          origin.dy + row * cell,
          cell,
          cell,
        ),
        black,
      );
    }
  }
  canvas.restore();
}
