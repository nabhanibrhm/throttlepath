/// Turns a recorded track into a Google Maps directions link.
///
/// Google Maps cannot follow a recorded line: a link carries a destination and a
/// few stops, and Google picks the road between them. So the stops are chosen to
/// pin the route's shape, and the UI has to say the result is close, not exact.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'geo.dart';

/// The most stops a directions link may carry, besides its destination.
const int kMaxMapsStops = 9;

/// A track that strays less than this from its stops needs no more of them.
/// Every stop interrupts navigation with an arrival, so spare ones cost the rider.
const double _shapeToleranceMeters = 150;

/// Start and end closer than this means the ride came back to where it began.
const double _roundTripMeters = 500;

bool isRoundTrip(List<LatLng> path) =>
    path.length >= 2 &&
    haversineMeters(path.first.latitude, path.first.longitude,
            path.last.latitude, path.last.longitude) <
        _roundTripMeters;

/// Up to [max] points strictly inside [path], in riding order, that best hold its
/// shape: each pick is the fix furthest from the line drawn so far.
List<LatLng> shapeStops(List<LatLng> path, {int max = kMaxMapsStops}) {
  if (path.length < 3) return const [];
  final picked = <int>[0, path.length - 1];
  while (picked.length - 2 < max) {
    var worst = _shapeToleranceMeters;
    int? at;
    for (var s = 0; s < picked.length - 1; s++) {
      for (var i = picked[s] + 1; i < picked[s + 1]; i++) {
        final d = _metersToSegment(path[i], path[picked[s]], path[picked[s + 1]]);
        if (d > worst) {
          worst = d;
          at = i;
        }
      }
    }
    if (at == null) break;
    picked
      ..add(at)
      ..sort();
  }
  return [for (final i in picked.sublist(1, picked.length - 1)) path[i]];
}

/// Distance from [p] to the segment [a]–[b], on a plane local to [p]. Accurate
/// far beyond what choosing a stop needs at any distance a ride covers.
double _metersToSegment(LatLng p, LatLng a, LatLng b) {
  const metersPerDegree = 111195.0;
  final kx = metersPerDegree * math.cos(p.latitude * math.pi / 180);
  final ax = (a.longitude - p.longitude) * kx;
  final ay = (a.latitude - p.latitude) * metersPerDegree;
  final dx = (b.longitude - a.longitude) * kx;
  final dy = (b.latitude - a.latitude) * metersPerDegree;
  final len2 = dx * dx + dy * dy;
  final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
  final x = ax + dx * t, y = ay + dy * t;
  return math.sqrt(x * x + y * y);
}

/// Back to the start of [path] along the roads it was ridden on.
Uri wayBackSameRoads(List<LatLng> path) =>
    _directions(path.first, shapeStops(path.reversed.toList()));

/// Back to the start of [path] by whatever road Google prefers.
Uri wayBackFastest(List<LatLng> path) => _directions(path.first, const []);

/// The ride again in its original direction, by way of its start.
Uri rideAgain(List<LatLng> path) => _directions(
    path.last, [path.first, ...shapeStops(path, max: kMaxMapsStops - 1)]);

/// No origin on purpose: Maps then starts from wherever the rider is now.
Uri _directions(LatLng destination, List<LatLng> stops) =>
    Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': _coord(destination),
      if (stops.isNotEmpty) 'waypoints': stops.map(_coord).join('|'),
      'travelmode': 'two-wheeler',
    });

/// Five decimals is about a metre.
String _coord(LatLng p) =>
    '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}';
