import '../core/route_key.dart';
import 'models/ride.dart';

/// Finished runs it takes before a route is worth a page of its own.
const int kMinRouteRuns = 3;

/// How far a run's distance may sit from the route's usual before it is a detour.
///
/// A route key only knows the ~5 km areas a ride began and ended in, so a ride
/// that took other roads, or a long loop out of the same neighbourhood, shares it.
/// Its time says nothing about the usual ride.
const double kDetourFraction = 0.20;

/// Runs on each side of the "getting faster?" comparison.
const int kTrendRuns = 5;

/// A difference smaller than this is one traffic light, not a trend.
const int kTrendNoiseSeconds = 30;

/// One ride of a route.
class RouteRun {
  const RouteRun(this.ride, {required this.isDetour});
  final Ride ride;
  final bool isDetour;
}

/// Every run of one route at one time of day, and the times worth quoting.
///
/// All times are *moving* time, like every other record in the app, so a stop for
/// fuel does not count against a run.
class RouteSummary {
  const RouteSummary({
    required this.key,
    required this.startPlace,
    required this.endPlace,
    required this.runs,
    required this.usualSeconds,
    required this.bestSeconds,
    required this.usualMeters,
    required this.trendSeconds,
  });

  final String key;
  final String? startPlace;
  final String? endPlace;

  /// Newest first, detours included.
  final List<RouteRun> runs;

  /// Median and shortest over the runs that are not detours.
  final int usualSeconds;
  final int bestSeconds;
  final double usualMeters;

  /// How the last [kTrendRuns] regular runs compare with the [kTrendRuns] before
  /// them. Negative is faster. Null until there are enough of both.
  final int? trendSeconds;

  RidePeriod? get period => parseRouteKey(key)?.period;

  Ride get latest => runs.first.ride;

  /// Newest first, without the detours.
  List<Ride> get regularRides =>
      [for (final r in runs) if (!r.isDetour) r.ride];
}

/// Groups [rides] into routes, most ridden first. Rides that are unfinished, have
/// no moving time, or were too short to be given a route are left out.
List<RouteSummary> summarizeRoutes(Iterable<Ride> rides) {
  final byKey = <String, List<Ride>>{};
  for (final ride in rides) {
    final key = ride.routeKey;
    if (key == null || key.isEmpty) continue;
    if (ride.endTime == null || ride.movingSeconds <= 0) continue;
    (byKey[key] ??= []).add(ride);
  }
  return [
    for (final MapEntry(:key, :value) in byKey.entries)
      if (value.length >= kMinRouteRuns) _summarize(key, value),
  ]..sort((a, b) {
      final byRuns = b.runs.length.compareTo(a.runs.length);
      return byRuns != 0
          ? byRuns
          : b.latest.startTime.compareTo(a.latest.startTime);
    });
}

RouteSummary _summarize(String key, List<Ride> rides) {
  final newestFirst = [...rides]
    ..sort((a, b) => b.startTime.compareTo(a.startTime));
  // A distance one of the runs really has, so at least that run is never a detour.
  final usualMeters = _lowerMedian([for (final r in rides) r.totalDistanceMeters]);
  final runs = [
    for (final r in newestFirst)
      RouteRun(r,
          isDetour: (r.totalDistanceMeters - usualMeters).abs() >
              usualMeters * kDetourFraction),
  ];
  final times = [for (final r in runs) if (!r.isDetour) r.ride.movingSeconds];
  return RouteSummary(
    key: key,
    startPlace: _mostCommon(newestFirst.map((r) => r.startPlace)),
    endPlace: _mostCommon(newestFirst.map((r) => r.endPlace)),
    runs: runs,
    usualSeconds: _median(times),
    bestSeconds: times.reduce((a, b) => a < b ? a : b),
    usualMeters: usualMeters,
    // Medians here too, so one bad day in traffic is not a trend.
    trendSeconds: times.length < kTrendRuns * 2
        ? null
        : _median(times.sublist(0, kTrendRuns)) -
            _median(times.sublist(kTrendRuns, kTrendRuns * 2)),
  );
}

double _lowerMedian(List<double> values) =>
    (values..sort())[(values.length - 1) ~/ 2];

int _median(List<int> values) {
  final s = [...values]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : ((s[mid - 1] + s[mid]) / 2).round();
}

/// The usual name wins: the same parking spot is not always geocoded the same way.
String? _mostCommon(Iterable<String?> names) {
  final counts = <String, int>{};
  for (final raw in names) {
    final name = raw?.trim() ?? '';
    if (name.isNotEmpty) counts[name] = (counts[name] ?? 0) + 1;
  }
  String? best;
  for (final MapEntry(:key, :value) in counts.entries) {
    if (best == null || value > counts[best]!) best = key;
  }
  return best;
}
