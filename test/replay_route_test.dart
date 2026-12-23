import 'package:flutter_test/flutter_test.dart';
import 'package:throttlepath/core/replay_bike.dart';
import 'package:throttlepath/core/replay_timeline.dart';
import 'package:throttlepath/data/models/track_point.dart';
import 'package:throttlepath/services/replay_route.dart';

final _t0 = DateTime(2026, 12, 18, 6);

/// Riding north, about 22 m a second, from [lat].
List<TrackPoint> stint(double lat, int startSecond, int seconds,
        {double lon = 107}) =>
    [
      for (var i = 0; i < seconds; i++)
        TrackPoint()
          ..latitude = lat + i * 0.0002
          ..longitude = lon
          ..speedMps = 22
          ..timestamp = _t0.add(Duration(seconds: startSecond + i)),
    ];

double _meters(TrackPoint a, TrackPoint b) =>
    (a.latitude - b.latitude).abs() * 111195;

void main() {
  final one = stint(-6.3, 0, 300);
  final two = stint(-6.24, 5000, 300);
  final trip = [...one, ...two];

  test('stints stay apart, with the pause between them unmeasured', () {
    final route = ReplayRoute(trip, stintStarts: [one.length]);
    expect(route.allPoints.points, hasLength(600));
    expect(route.allPoints.stintStarts, [300]);
    // The pause is not riding time.
    expect(route.path!.samples.last.movingSeconds, closeTo(598, 1));
  });

  test('a short stint far from the others is still part of the trip', () {
    final far = stint(-6.9, 3000, 40, lon: 107.6);
    final points = [...one, ...far, ...two];
    final route = ReplayRoute(points,
        stintStarts: [one.length, one.length + far.length]);
    expect(route.allPoints.points, hasLength(points.length));
    expect(route.allPoints.stintStarts, [300, 340]);
  });

  test('the card is cut in the same places as the video', () {
    final route = ReplayRoute(trip, stintStarts: [one.length]);
    final card = route.trimmedPoints;
    expect(card.points.first, isNot(trip.first));
    for (final p in card.points) {
      expect(_meters(trip.first, p), greaterThan(499));
      expect(_meters(trip.last, p), greaterThan(499));
    }
    // The stint boundary still points at the second stint's first fix.
    expect(card.points[card.stintStarts.single], same(two.first));
    expect(route.trim!.runs.expand((r) => r), hasLength(card.points.length));
  });

  test('an empty or tiny track gives nothing, without failing', () {
    expect(ReplayRoute([]).path, isNull);
    expect(ReplayRoute([]).trim, isNull);
    expect(ReplayRoute(one.sublist(0, 1)).path, isNull);
    final tiny = ReplayRoute(one.sublist(0, 5));
    expect(tiny.trim, isNull);
    expect(tiny.trimmedPoints.points, hasLength(5));
  });

  test('long rides get more place lookups, within reason', () {
    expect(ReplayAreas.lookupsFor(14600), 15);
    expect(ReplayAreas.lookupsFor(133000), 32);
  });

  test('an unknown saved bike falls back to the first', () {
    expect(ReplayBike.fromTag('scooter'), ReplayBike.scooter);
    expect(ReplayBike.fromTag('hovercraft'), ReplayBike.roadster);
  });
}
