import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:throttlepath/core/replay_timeline.dart';

final _t0 = DateTime(2026, 12, 22, 5, 23);

ReplayFix fix(double x, double y, int second, {double kmh = 40}) => (
      // About a street's width per unit, somewhere near Jakarta.
      world: Offset(204 + x / 10000, 132 + y / 10000),
      speedKmh: kmh,
      time: _t0.add(Duration(seconds: second)),
    );

void main() {
  test('too little track gives nothing to replay', () {
    expect(ReplayPath.build([]), isNull);
    expect(ReplayPath.build([[fix(0, 0, 0)]]), isNull);
    expect(ReplayPath.build([[fix(0, 0, 0), fix(0, 0, 60)]]), isNull);
  });

  test('a stop takes no replay time and no moving time', () {
    final path = ReplayPath.build([
      [
        fix(0, 0, 0),
        fix(100, 0, 10),
        fix(100, 0, 310, kmh: 0),
        fix(200, 0, 320),
      ],
    ])!;
    expect(path.at(0.5).world.dx, closeTo(204.01, 1e-6));
    expect(path.samples.last.movingSeconds, closeTo(20, 1e-6));
  });

  test('a blackout is marked and adds no distance', () {
    final path = ReplayPath.build([
      [fix(0, 0, 0), fix(100, 0, 10)],
      [fix(300, 0, 400), fix(400, 0, 410)],
    ])!;
    expect(path.at(0.5).gap, isTrue);
    expect(path.at(0.1).gap, isFalse);
    expect(path.at(0.5).ridden, closeTo(0.5, 0.01));
    expect(path.samples.last.ridden, 1);
  });

  test('headings run clockwise from north and never jump at 360', () {
    final east = ReplayPath.build([
      [fix(0, 0, 0), fix(100, 0, 10)]
    ])!;
    expect(east.at(0.5).heading, closeTo(90, 1e-6));

    final circle = ReplayPath.build([
      [
        for (var i = 0; i <= 720; i += 5)
          fix(500 * math.sin(i * math.pi / 180),
              -500 * math.cos(i * math.pi / 180), i),
      ]
    ])!;
    for (var i = 1; i < circle.samples.length; i++) {
      expect(
          (circle.samples[i].heading - circle.samples[i - 1].heading).abs(),
          lessThan(5));
    }
  });

  test('opens and closes on the whole route, and rides in between', () {
    final path = ReplayPath.build([
      [fix(0, 0, 0), fix(300, 900, 60), fix(700, 1500, 120)]
    ])!;
    final line = ReplayTimeline(path);
    const frame = Rect.fromLTWH(
        0, 0, ReplayTimeline.width, ReplayTimeline.height);
    for (final t in [0.0, line.seconds.toDouble()]) {
      final view = line.viewAt(t);
      expect(view.tilt, 0);
      for (final s in path.samples) {
        expect(frame.contains(view.project(s.world).$1), isTrue);
      }
    }
    expect(line.viewAt(0).progress, 0);
    expect(line.viewAt(line.seconds.toDouble()).ending, 1);
    for (var t = 2.7; t < 11; t += 0.25) {
      final view = line.viewAt(t);
      expect(view.closeness, 1);
      final (bike, _) = view.project(path.at(view.progress).world);
      expect((bike - view.anchor).distance, lessThan(40));
    }
  });

  test('a longer video only stretches the riding', () {
    final path = ReplayPath.build([
      [fix(0, 0, 0), fix(300, 900, 60)]
    ])!;
    for (final seconds in [
      ReplayTimeline.minSeconds,
      ReplayTimeline.maxSeconds,
    ]) {
      final line = ReplayTimeline(path, seconds: seconds);
      expect(line.rideSeconds, closeTo(seconds - 6.6, 1e-9));
      expect(line.viewAt(2.6 + line.rideSeconds / 2).progress,
          closeTo(0.5, 1e-9));
      expect(line.viewAt(seconds - 0.1).ending, 1);
    }
  });

  test('area names change halfway between lookups', () {
    final areas = ReplayAreas(['A', 'A', 'B']);
    expect(areas.at(0).name, 'A');
    expect(areas.at(0.74).name, 'A');
    expect(areas.at(0.76).name, 'B');
    expect(areas.at(0.75).toChange, closeTo(0, 1e-9));
    expect(areas.at(0.5).toChange, closeTo(0.25, 1e-9));
  });

  test('one failed lookup is bridged, but unknown stretches stay blank', () {
    expect(ReplayAreas(['A', null, 'A']).at(0.5).name, 'A');
    expect(ReplayAreas(['A', null, 'B']).at(0.5).name, isNull);
    expect(ReplayAreas(['A', null, null, 'A']).at(0.4).name, isNull);
    expect(ReplayAreas.none.at(0.5).name, isNull);
  });

  group('hiding the start and end', () {
    // 0.001 of a world unit is about 155 m near Jakarta.
    List<ReplayFix> line(int from, int to) =>
        [for (var i = from; i <= to; i++) fix(i * 1.0, 0, i)];

    test('nothing within 500 m of either end is left', () {
      final run = line(0, 1000);
      final trim = ReplayTrim.of([run])!;
      expect(trim.meters, 500);
      for (final f in trim.runs.expand((r) => r)) {
        expect(ReplayTrim.metersBetween(run.first, f), greaterThan(500));
        expect(ReplayTrim.metersBetween(run.last, f), greaterThan(500));
      }
      // And no more than needed.
      expect(ReplayTrim.metersBetween(run.first, trim.runs.first.first),
          lessThan(520));
    });

    test('distance is real metres at this latitude', () {
      // One degree of longitude on the equator.
      final d = ReplayTrim.metersBetween(
        (world: const Offset(128, 128), speedKmh: 0, time: _t0),
        (world: const Offset(128 + 256 / 360, 128), speedKmh: 0, time: _t0),
      );
      expect(d, closeTo(111319, 1));
    });

    test('winding streets near the start stay hidden', () {
      // 900 m of road that never gets more than about 150 m from the start.
      final winding = [
        for (var i = 0; i < 60; i++) fix(i.isEven ? 0 : 10, 0, i),
        for (var i = 0; i <= 1000; i++) fix(i * 1.0, 0, 60 + i),
      ];
      final trim = ReplayTrim.of([winding])!;
      expect(ReplayTrim.metersBetween(winding.first, trim.runs.first.first),
          greaterThan(500));
    });

    test('a short ride hides less, a very short one cannot', () {
      final short = ReplayTrim.of([line(0, 80)])!;
      expect(short.meters, inInclusiveRange(100, 400));
      expect(ReplayTrim.of([line(0, 10)]), isNull);
      expect(ReplayTrim.of([]), isNull);
    });

    test('a loop hides both ends around the same place', () {
      final loop = [
        for (var i = 0; i <= 360; i++)
          fix(200 * math.cos(i * math.pi / 180),
              200 * math.sin(i * math.pi / 180), i),
      ];
      for (final f in ReplayTrim.of([loop])!.runs.expand((r) => r)) {
        expect(ReplayTrim.metersBetween(loop.first, f), greaterThan(500));
      }
    });

    test('a stray first fix does not move the hidden place', () {
      final stray = [fix(-5000, 0, 0)];
      final ride = line(1, 1000);
      final trim = ReplayTrim.of([stray, ride], first: 1)!;
      expect(trim.runs, hasLength(1));
      expect(ReplayTrim.metersBetween(ride.first, trim.runs.first.first),
          greaterThan(500));
    });

    test('blackouts stay blackouts, and area names stay in place', () {
      final trim = ReplayTrim.of([line(0, 400), line(600, 1000)])!;
      expect(trim.runs, hasLength(2));
      final whole = ReplayAreas(['A', 'A', 'B', 'B', 'B']);
      final part = whole.within(trim.from, trim.to);
      final change = (0.375 - trim.from) / (trim.to - trim.from);
      expect(part.at(change - 0.01).name, 'A');
      expect(part.at(change + 0.01).name, 'B');
      expect(part.at(change).toChange, closeTo(0, 1e-9));
    });
  });

  test('the visible area reaches every corner of a tilted frame', () {
    final path = ReplayPath.build([
      [fix(0, 0, 0), fix(300, 900, 60)]
    ])!;
    final view = ReplayTimeline(path).viewAt(6);
    final area = view.visible(ReplayTimeline.width, ReplayTimeline.height);
    // The far edge of what is visible lands at the top of the frame or above.
    expect(view.project(area.topCenter).$1.dy, lessThanOrEqualTo(0));
    expect(view.project(area.bottomCenter).$1.dy,
        greaterThanOrEqualTo(ReplayTimeline.height));
  });

  test('a tiny ride does not zoom past the last map level', () {
    final path = ReplayPath.build([
      [fix(0, 0, 0), fix(0.01, 0, 5)]
    ])!;
    expect(ReplayTimeline(path).overviewScale, math.pow(2, 15));
  });
}
