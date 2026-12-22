import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

/// Route line width, in logical pixels, for a map at [zoom].
///
/// Full weight at street level, thinning to half once a whole city is in view: a
/// fixed width covers more road the further out the map is, until a long trip
/// reads as a slab and parallel stints merge. Stepped by half pixels so a pinch
/// restyles the line a handful of times rather than every frame.
double routeLineWidth(double zoom) {
  const farZoom = 11.0, nearZoom = 15.0;
  const farWidth = 2.5, nearWidth = 5.0;
  final t = ((zoom - farZoom) / (nearZoom - farZoom)).clamp(0.0, 1.0);
  return ((farWidth + (nearWidth - farWidth) * t) * 2).round() / 2;
}

/// Width of the dashed line across a blackout, kept lighter than the route.
double gapLineWidth(double routeWidth) => routeWidth * 0.7;

/// How far, in the map library's pixel units, a drawn line may stray from the
/// recorded track. The library multiplies this by the screen density and holds it
/// for a whole zoom level, so its default cuts corners by a couple of pixels on a
/// phone: enough to turn a far-out route into straight facets. This keeps the
/// error under half a pixel while still dropping points nobody could see.
const double _simplification = 0.05;

/// A [PolylineLayer] whose lines are rebuilt when [routeLineWidth] steps.
///
/// The layer is held between steps because a new one throws away its projected
/// and simplified points, which would otherwise happen on every pan frame.
class RouteLineLayer extends StatefulWidget {
  const RouteLineLayer({super.key, required this.linesFor});

  /// Builds the lines for a given route width.
  final List<Polyline> Function(double width) linesFor;

  @override
  State<RouteLineLayer> createState() => _RouteLineLayerState();
}

class _RouteLineLayerState extends State<RouteLineLayer> {
  double? _width;
  PolylineLayer? _layer;

  @override
  void didUpdateWidget(RouteLineLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _layer = null;
  }

  @override
  Widget build(BuildContext context) {
    final width = routeLineWidth(MapCamera.of(context).zoom);
    if (_layer == null || width != _width) {
      _width = width;
      _layer = PolylineLayer(
        polylines: widget.linesFor(width),
        simplificationTolerance: _simplification,
      );
    }
    return _layer!;
  }
}
