import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// One recorded fix, placed on the flat map.
///
/// [world] is Web Mercator at zoom 0, where the whole earth is 256 units square;
/// multiply by `2^zoom` for pixels at a zoom.
typedef ReplayFix = ({Offset world, double speedKmh, DateTime time});

/// A point of the replay, all of it interpolated.
typedef ReplaySample = ({
  Offset world,
  double speedKmh,

  /// Seconds of riding so far, stops left out.
  double movingSeconds,

  /// Share of the ride's distance covered so far, blackouts left out.
  double ridden,

  /// Degrees clockwise from north, never wrapped, so it can be interpolated.
  double heading,

  /// Whether the stretch ending here is a GPS blackout: nothing was measured.
  bool gap,
});

/// A ride resampled to points evenly spaced along the road.
///
/// Even spacing is what lets the replay run at a steady pace: played by the clock
/// a 15-second video would spend most of itself waiting at traffic lights.
class ReplayPath {
  const ReplayPath._(this.samples, this.bounds);

  final List<ReplaySample> samples;
  final Rect bounds;

  static const int sampleCount = 600;

  /// Slower than this is a stop, not riding.
  static const double _movingKmh = 3;

  /// Null when there is too little track to animate. [runs] are the stretches
  /// between blackouts, as `segmentTrack` returns them.
  static ReplayPath? build(List<List<ReplayFix>> runs) {
    final fixes = <ReplayFix>[];
    final startsRun = <int>{};
    for (final run in runs) {
      if (run.isEmpty) continue;
      if (fixes.isNotEmpty) startsRun.add(fixes.length);
      fixes.addAll(run);
    }
    if (fixes.length < 2) return null;

    final along = List<double>.filled(fixes.length, 0);
    final ridden = List<double>.filled(fixes.length, 0);
    final moving = List<double>.filled(fixes.length, 0);
    for (var i = 1; i < fixes.length; i++) {
      final step = (fixes[i].world - fixes[i - 1].world).distance;
      final gap = startsRun.contains(i);
      final seconds =
          fixes[i].time.difference(fixes[i - 1].time).inMilliseconds / 1000;
      along[i] = along[i - 1] + step;
      ridden[i] = ridden[i - 1] + (gap ? 0 : step);
      moving[i] = moving[i - 1] +
          (gap || fixes[i].speedKmh < _movingKmh ? 0 : math.max(0, seconds));
    }
    if (along.last <= 0 || ridden.last <= 0) return null;

    final flat = <ReplaySample>[];
    var j = 0;
    for (var k = 0; k <= sampleCount; k++) {
      final at = along.last * k / sampleCount;
      while (j < fixes.length - 2 && along[j + 1] < at) {
        j++;
      }
      final span = along[j + 1] - along[j];
      final t = span <= 0 ? 0.0 : ((at - along[j]) / span).clamp(0.0, 1.0);
      flat.add((
        world: Offset.lerp(fixes[j].world, fixes[j + 1].world, t)!,
        speedKmh: _mix(fixes[j].speedKmh, fixes[j + 1].speedKmh, t),
        movingSeconds: _mix(moving[j], moving[j + 1], t),
        ridden: _mix(ridden[j], ridden[j + 1], t) / ridden.last,
        heading: 0,
        gap: startsRun.contains(j + 1),
      ));
    }

    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final s in flat) {
      minX = math.min(minX, s.world.dx);
      maxX = math.max(maxX, s.world.dx);
      minY = math.min(minY, s.world.dy);
      maxY = math.max(maxY, s.world.dy);
    }
    return ReplayPath._(
        _withHeadings(flat), Rect.fromLTRB(minX, minY, maxX, maxY));
  }

  /// Direction over a stretch of road rather than between two neighbours, so GPS
  /// wobble does not make the bike twitch.
  static List<ReplaySample> _withHeadings(List<ReplaySample> flat) {
    const reach = 5;
    final out = <ReplaySample>[];
    double? last;
    for (var i = 0; i < flat.length; i++) {
      final d = flat[math.min(flat.length - 1, i + reach)].world -
          flat[math.max(0, i - reach)].world;
      var h = d.distance <= 0
          ? (last ?? 0)
          : math.atan2(d.dx, -d.dy) * 180 / math.pi;
      if (last != null) h = last + _wrap(h - last);
      last = h;
      final s = flat[i];
      out.add((
        world: s.world,
        speedKmh: s.speedKmh,
        movingSeconds: s.movingSeconds,
        ridden: s.ridden,
        heading: h,
        gap: s.gap,
      ));
    }
    return out;
  }

  static double _wrap(double degrees) => (degrees + 540) % 360 - 180;

  /// The replay [u] of the way along, 0 to 1.
  ReplaySample at(double u) {
    final q = u.clamp(0.0, 1.0) * (samples.length - 1);
    final i = math.min(samples.length - 2, q.floor());
    final a = samples[i], b = samples[i + 1], t = q - i;
    return (
      world: Offset.lerp(a.world, b.world, t)!,
      speedKmh: _mix(a.speedKmh, b.speedKmh, t),
      movingSeconds: _mix(a.movingSeconds, b.movingSeconds, t),
      ridden: _mix(a.ridden, b.ridden, t),
      heading: _mix(a.heading, b.heading, t),
      gap: b.gap,
    );
  }

  /// Where the camera looks at [u]: the road averaged over a short stretch, so the
  /// map glides while the bike follows every bend.
  Offset cameraAt(double u) {
    const reach = 6;
    var sum = Offset.zero;
    for (var k = -reach; k <= reach; k++) {
      sum += at(u + k / sampleCount).world;
    }
    return sum / (reach * 2 + 1);
  }
}

double _mix(double a, double b, double t) => a + (b - a) * t;

/// A ride with the places it began and ended cut off, for posting in public.
class ReplayTrim {
  const ReplayTrim._(
      this.runs, this.first, this.last, this.meters, this.from, this.to);

  final List<List<ReplayFix>> runs;

  /// The first and last fix kept, counted through all the runs it was cut from.
  final int first, last;

  /// Nothing before the ride first got this far from its start, or after it last
  /// was this far from its end, is in [runs].
  final double meters;

  /// The share of the whole route that is left, as positions 0 to 1 on it.
  final double from, to;

  static const double fullMeters = 500;

  /// Tried in turn, so a short ride still hides something.
  static const _radii = [fullMeters, 400.0, 300.0, 200.0, 100.0];

  /// Less of the ride than this left over is not worth a video.
  static const double _minLeft = 0.4;

  /// Measured in a straight line and not along the road: 500 m of winding streets
  /// can end around the corner from where it began.
  ///
  /// [first] and [last] are where the ride really began and ended, counted
  /// through all [runs]; a stray fix outside them is dropped, or the cut would be
  /// made around the wrong place. Null when the ride is too short to hide
  /// anything.
  static ReplayTrim? of(List<List<ReplayFix>> runs, {int first = 0, int? last}) {
    final fixes = [for (final run in runs) ...run];
    final end = last ?? fixes.length - 1;
    if (end - first < 2) return null;
    final startsRun = <int>{};
    var at = 0;
    for (final run in runs) {
      startsRun.add(at);
      at += run.length;
    }
    final along = List<double>.filled(fixes.length, 0);
    final ridden = List<double>.filled(fixes.length, 0);
    for (var i = 1; i < fixes.length; i++) {
      final step = (fixes[i].world - fixes[i - 1].world).distance;
      along[i] = along[i - 1] + step;
      ridden[i] = ridden[i - 1] + (startsRun.contains(i) ? 0 : step);
    }
    final whole = ridden[end] - ridden[first];
    if (whole <= 0) return null;

    for (final radius in _radii) {
      var i = first, j = end;
      while (i < end && metersBetween(fixes[first], fixes[i]) <= radius) {
        i++;
      }
      while (j > i && metersBetween(fixes[end], fixes[j]) <= radius) {
        j--;
      }
      if (j <= i || ridden[j] - ridden[i] < whole * _minLeft) continue;
      var offset = 0;
      final kept = <List<ReplayFix>>[];
      for (final run in runs) {
        final a = math.max(i - offset, 0);
        final b = math.min(j + 1 - offset, run.length);
        if (a < b) kept.add(run.sublist(a, b));
        offset += run.length;
      }
      return ReplayTrim._(
          kept, i, j, radius, along[i] / along.last, along[j] / along.last);
    }
    return null;
  }

  /// Ground distance between two nearby fixes: Web Mercator stretches with
  /// latitude, by one over its cosine.
  static double metersBetween(ReplayFix a, ReplayFix b) {
    final y = math.pi * (1 - (a.world.dy + b.world.dy) / 256);
    final cosLatitude = 2 / (math.exp(y) + math.exp(-y));
    return (a.world - b.world).distance * 40075016.686 / 256 * cosLatitude;
  }
}

/// What the camera sees at one moment.
class ReplayView {
  const ReplayView({
    required this.closeness,
    required this.progress,
    required this.center,
    required this.scale,
    required this.tilt,
    required this.anchor,
    required this.ending,
  });

  /// 0 is the whole ride from straight above, 1 is riding along with the bike.
  final double closeness;

  /// How far along the ride the bike is, 0 to 1.
  final double progress;

  /// World point under [anchor], and logical pixels per world unit there.
  final Offset center;
  final double scale;
  final double tilt;
  final Offset anchor;

  /// 0 until the ride is over, 1 once the whole route is back in view.
  final double ending;

  /// Viewer distance of the perspective, in logical pixels.
  static const double perspective = 1940;

  /// Screen position of a world point, and how magnified it is there.
  (Offset, double) project(Offset world) {
    final d = (world - center) * scale;
    final f = perspective / (perspective - d.dy * math.sin(tilt));
    return (anchor + Offset(d.dx * f, d.dy * math.cos(tilt) * f), f);
  }

  /// World rectangle the frame can see.
  Rect visible(double width, double height) {
    Rect? box;
    for (final corner in [
      Offset.zero,
      Offset(width, 0),
      Offset(0, height),
      Offset(width, height),
    ]) {
      final s = corner - anchor;
      final v = s.dy *
          perspective /
          (perspective * math.cos(tilt) + s.dy * math.sin(tilt));
      final h = s.dx * (perspective - v * math.sin(tilt)) / perspective;
      final p = center + Offset(h, v) / scale;
      final r = Rect.fromCenter(center: p, width: 0, height: 0);
      box = box == null ? r : box.expandToInclude(r);
    }
    return box!.inflate(4 / scale);
  }
}

/// Whole route, dive to the start, the ride, back out, hold on the result.
class ReplayTimeline {
  ReplayTimeline(this.path, {this.seconds = defaultSeconds})
      : assert(seconds >= minSeconds),
        overviewScale = _overviewScale(path.bounds),
        rideScale = _rideScale(_overviewScale(path.bounds));

  final ReplayPath path;
  final double overviewScale;
  final double rideScale;

  /// The frame, in logical pixels; exported at twice this.
  static const double width = 540, height = 960;

  /// Length of the whole video. Only the riding part stretches with it.
  final int seconds;

  static const int minSeconds = 10, defaultSeconds = 15, maxSeconds = 60;

  static const double _open = 1.0, _dive = 1.6, _rise = 1.6, _hold = 2.4;

  /// How long the bike is on the move.
  double get rideSeconds => seconds - _open - _dive - _rise - _hold;

  static const double _maxTilt = 48 * math.pi / 180;
  static const _overviewAnchor = Offset(width / 2, 490);
  static const _rideAnchor = Offset(width / 2, 560);

  static double _overviewScale(Rect b) {
    // A lap of a car park would otherwise zoom past the last map level.
    final fit = math.min(420 / math.max(b.width, 1e-9),
        552 / math.max(b.height, 1e-9));
    return math.min(fit, math.pow(2, 15).toDouble());
  }

  static double _rideScale(double overview) =>
      math.max(overview, math.min(overview * 3.7, math.pow(2, 16.5).toDouble()));

  static double _ease(double t) =>
      t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3) / 2;

  /// A little past halfway, where there is some line to see.
  ReplayView get midRide => viewAt(_open + _dive + rideSeconds * 0.55);

  ReplayView viewAt(double t) {
    final ride = rideSeconds;
    double close, u, ending = 0;
    if (t < _open) {
      (close, u) = (0, 0);
    } else if (t < _open + _dive) {
      (close, u) = (_ease((t - _open) / _dive), 0);
    } else if (t < _open + _dive + ride) {
      final q = (t - _open - _dive) / ride;
      // Pulls away and rolls to a stop without crawling in between.
      (close, u) = (1, q * q * (3 - 2 * q) * 0.35 + q * 0.65);
    } else if (t < _open + _dive + ride + _rise) {
      close = 1 - _ease((t - _open - _dive - ride) / _rise);
      (u, ending) = (1, 1 - close);
    } else {
      (close, u, ending) = (0, 1, 1);
    }
    return ReplayView(
      closeness: close,
      progress: u,
      center: Offset.lerp(path.bounds.center, path.cameraAt(u), close)!,
      scale: math.exp(_mix(math.log(overviewScale), math.log(rideScale), close)),
      tilt: _maxTilt * close,
      anchor: Offset.lerp(_overviewAnchor, _rideAnchor, close)!,
      ending: ending,
    );
  }
}

/// The districts a ride passes through, from place names looked up at a few
/// points along it.
class ReplayAreas {
  /// [names] were looked up at evenly spaced points from start to finish; null
  /// where the lookup failed.
  ReplayAreas(List<String?> names)
      : _names = _bridged(names),
        _from = 0,
        _to = 1;

  static const none = ReplayAreas._([]);

  const ReplayAreas._(this._names, [this._from = 0, this._to = 1]);

  final List<String?> _names;
  final double _from, _to;

  /// The same places for a video of only the stretch [from]..[to] of the route.
  ReplayAreas within(double from, double to) => ReplayAreas._(_names, from, to);

  /// How many lookups a ride of [meters] deserves: about one per kilometre,
  /// capped because the phone's lookup service refuses long bursts.
  static int lookupsFor(double meters) => (meters / 1000).ceil().clamp(4, 32);

  /// Where along the ride lookup [i] of [count] belongs, 0 to 1.
  static double positionOf(int i, int count) => count < 2 ? 0 : i / (count - 1);

  /// A single failed lookup between two that agree is that same place. Anything
  /// longer stays blank rather than naming somewhere nobody checked.
  static List<String?> _bridged(List<String?> names) => [
        for (var i = 0; i < names.length; i++)
          names[i] ??
              (i > 0 && i < names.length - 1 && names[i - 1] == names[i + 1]
                  ? names[i - 1]
                  : null),
      ];

  /// The area at [u], and how far (in the same 0 to 1) the nearest change is.
  ({String? name, double toChange}) at(double u) {
    if (_names.isEmpty) return (name: null, toChange: double.infinity);
    final last = _names.length - 1;
    final span = _to - _from;
    final q = (_from + u.clamp(0.0, 1.0) * span) * last;
    final i = q.round();
    var toChange = double.infinity;
    for (var k = 0; k < last; k++) {
      if (_names[k] != _names[k + 1]) {
        toChange = math.min(toChange, (q - k - 0.5).abs() / last / span);
      }
    }
    return (name: _names[i], toChange: toChange);
  }
}
