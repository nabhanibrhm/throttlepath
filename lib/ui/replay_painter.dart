import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/replay_timeline.dart';
import '../core/speed_palette.dart';
import '../core/units.dart';

/// A map tile address.
typedef ReplayTile = ({int z, int x, int y});

/// The words and totals of a replay.
class ReplayFacts {
  const ReplayFacts({
    required this.title,
    required this.date,
    required this.distanceMeters,
    required this.movingSeconds,
    required this.averageKmh,
    required this.topKmh,
    required this.unit,
  });

  final String title;
  final String date;
  final double distanceMeters;
  final int movingSeconds;
  final double averageKmh;
  final double topKmh;
  final SpeedUnit unit;
}

/// Draws single frames of a replay. Everything it needs is already decoded, so a
/// frame is the same however long it takes to draw.
class ReplayPainter {
  ReplayPainter({
    required this.timeline,
    required this.facts,
    required this.bike,
    required this.logo,
    this.showEnds = true,
    this.showStats = true,
    this.areas = ReplayAreas.none,
  })  : _overviewZoom = _zoomFor(timeline.overviewScale),
        _rideZoom = _zoomFor(timeline.rideScale);

  final ReplayTimeline timeline;
  final ReplayFacts facts;

  /// Sheet of [_directions] pictures of the bike, [_columns] to a row, turning
  /// clockwise from facing away.
  final ui.Image bike;

  final ReplayAreas areas;

  /// The white path mark, transparent around it.
  final ui.Image logo;

  /// Whether to mark where the route starts and ends. Off when those are not
  /// the ride's real ends.
  final bool showEnds;

  /// Off when a share card on top already has the numbers.
  final bool showStats;

  final int _overviewZoom;
  final int _rideZoom;

  void dispose() {
    bike.dispose();
    logo.dispose();
  }

  static const int _directions = 72, _columns = 9;

  /// Where the tyres touch the ground, as a fraction of the picture's height.
  static const double _bikeGround = 0.662;
  static const double _bikeSize = 120;

  static int _zoomFor(double scale) =>
      (math.log(scale) / math.ln2).round().clamp(2, 17);

  /// How much of the close-up map shows over the overview map.
  static double _closeMap(double closeness) =>
      ((closeness - 0.45) / 0.2).clamp(0.0, 1.0);

  /// Every tile [view] needs, overview first.
  List<ReplayTile> tilesFor(ReplayView view) {
    final close = _closeMap(view.closeness);
    final area = view.visible(ReplayTimeline.width, ReplayTimeline.height);
    return [
      if (close < 1) ..._tilesIn(area, _overviewZoom),
      if (close > 0 && _rideZoom != _overviewZoom)
        ..._tilesIn(area, _rideZoom)
      else if (close >= 1)
        ..._tilesIn(area, _rideZoom),
    ];
  }

  static Iterable<ReplayTile> _tilesIn(Rect world, int z) sync* {
    final n = math.pow(2, z).toInt(), size = 256 / n;
    int at(double v) => (v / size).floor().clamp(0, n - 1);
    for (var y = at(world.top); y <= at(world.bottom); y++) {
      for (var x = at(world.left); x <= at(world.right); x++) {
        yield (z: z, x: x, y: y);
      }
    }
  }

  void paint(Canvas canvas, ReplayView view, Map<ReplayTile, ui.Image> tiles) {
    const w = ReplayTimeline.width, h = ReplayTimeline.height;
    canvas.drawRect(const Rect.fromLTWH(0, 0, w, h),
        Paint()..color = const Color(0xFF141416));
    _paintMap(canvas, view, tiles);
    _paintRoute(canvas, view);
    _paintBike(canvas, view);
    _paintArea(canvas, view);
    _shade(canvas, const Rect.fromLTWH(0, 0, w, 260), 0.8, 0);
    _shade(canvas, const Rect.fromLTWH(0, h - 300, w, 300), 0, 0.88);
    _paintWords(canvas, view);
  }

  void _paintMap(
      Canvas canvas, ReplayView view, Map<ReplayTile, ui.Image> tiles) {
    canvas.save();
    canvas.transform((Matrix4.translationValues(
            view.anchor.dx, view.anchor.dy, 0)
          ..multiply(Matrix4.identity()
            ..setEntry(3, 2, -1 / ReplayView.perspective))
          ..multiply(Matrix4.rotationX(view.tilt)))
        .storage);
    final close = _closeMap(view.closeness);
    for (final tile in tilesFor(view)) {
      final image = tiles[tile];
      if (image == null) continue;
      final alpha = tile.z == _rideZoom && close > 0 ? close : 1.0;
      final size = 256 / math.pow(2, tile.z);
      // Relative to the camera in doubles first: the canvas only has 32-bit
      // floats, too coarse for a street's position on the whole earth.
      final corner =
          (Offset(tile.x * size, tile.y * size) - view.center) * view.scale;
      final edge = size * view.scale;
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        // A hair oversized, or the seams between tiles show.
        Rect.fromLTWH(corner.dx, corner.dy, edge, edge).inflate(0.4),
        Paint()
          ..isAntiAlias = false
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, alpha),
      );
    }
    canvas.restore();
  }

  void _paintRoute(Canvas canvas, ReplayView view) {
    final samples = timeline.path.samples;
    final n = samples.length - 1;
    final width = 4.6 + 4.4 * view.closeness;
    final ball = 8.5 + 2.5 * view.closeness;
    if (view.progress > 0) {
      final last = (view.progress * n).floor();
      final points = <Offset>[], sizes = <double>[];
      for (var i = 0; i <= last; i++) {
        final (p, f) = view.project(samples[i].world);
        points.add(p);
        sizes.add(f);
      }
      final (tip, f) = view.project(timeline.path.at(view.progress).world);
      points.add(tip);
      sizes.add(f);

      _paintLine(canvas, points, sizes, width);
    }
    if (!showEnds) return;
    _ball(canvas, view, samples.first.world, ball, Colors.white, Colors.black);
    if (view.progress >= 1) {
      _ball(canvas, view, samples.last.world, ball, Colors.black, Colors.white);
    }
  }

  static const int _bands = 32;

  /// Neighbouring pieces of the same speed colour go down as one stroke, and
  /// pieces outside the frame not at all: drawn singly, the line alone took half
  /// the time of the whole video.
  void _paintLine(
      Canvas canvas, List<Offset> points, List<double> sizes, double width) {
    final samples = timeline.path.samples;
    final n = samples.length - 1;
    const frame =
        Rect.fromLTWH(0, 0, ReplayTimeline.width, ReplayTimeline.height);
    final near = frame.inflate(width * 2);

    // -1 is a blackout, -2 is out of sight.
    int kindOf(int i) {
      if (!near.overlaps(Rect.fromPoints(points[i - 1], points[i])
          .inflate(0.01))) {
        return -2;
      }
      if (samples[math.min(i, n)].gap) return -1;
      if (facts.topKmh <= 0) return 0;
      final share = samples[i - 1].speedKmh / facts.topKmh;
      return (share.clamp(0.0, 1.0) * (_bands - 1)).round();
    }

    final kinds = [for (var i = 1; i < points.length; i++) kindOf(i)];
    final casing = Path();
    final strokes = <(Path, int, double)>[];
    var start = 0;
    while (start < kinds.length) {
      final kind = kinds[start];
      var end = start + 1;
      // Short enough that one width does for the whole stroke in perspective.
      while (end < kinds.length && end - start < 12 && kinds[end] == kind) {
        end++;
      }
      if (kind != -2) {
        final path = Path()..moveTo(points[start].dx, points[start].dy);
        for (var i = start + 1; i <= end; i++) {
          path.lineTo(points[i].dx, points[i].dy);
        }
        strokes.add((path, kind, math.min(1.25, sizes[(start + end) ~/ 2])));
        if (kind >= 0) {
          casing.addPath(path, Offset.zero);
        }
      }
      start = end;
    }

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
        casing,
        line
          ..color = const Color(0x8C000000)
          ..strokeWidth = width + 4);
    for (final (path, kind, size) in strokes) {
      // Dimmed and thin through a blackout: no speed was measured there.
      canvas.drawPath(
          path,
          line
            ..color = kind < 0
                ? const Color(0x59FFFFFF)
                : SpeedPalette.at(kind / (_bands - 1))
            ..strokeWidth = (kind < 0 ? 0.5 : 1) * width * size);
    }
  }

  void _ball(Canvas canvas, ReplayView view, Offset world, double radius,
      Color fill, Color ring) {
    final (p, f) = view.project(world);
    canvas.drawCircle(p, radius * f + 1.75, Paint()..color = ring);
    canvas.drawCircle(p, radius * f - 1.75, Paint()..color = fill);
  }

  void _paintBike(Canvas canvas, ReplayView view) {
    final shown = ((view.closeness - 0.25) / 0.4).clamp(0.0, 1.0);
    if (shown == 0) return;
    final here = timeline.path.at(view.progress);
    final (p, _) = view.project(here.world);
    final cell = bike.width / _columns;
    final k = (here.heading / (360 / _directions)).round() % _directions;
    final size = _bikeSize * (0.55 + 0.45 * view.closeness);
    canvas.drawImageRect(
      bike,
      Rect.fromLTWH((k % _columns) * cell, (k ~/ _columns) * cell, cell, cell)
          .deflate(0.5),
      Rect.fromLTWH(
          p.dx - size / 2, p.dy - size * _bikeGround, size, size),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, shown),
    );
  }

  /// The district the bike is in, on a tag above the rider.
  void _paintArea(Canvas canvas, ReplayView view) {
    if (view.closeness < 1 || view.progress <= 0 || view.progress >= 1) return;
    final (:name, :toChange) = areas.at(view.progress);
    if (name == null) return;
    // Fades out and back in around a change, and at both ends of the ride.
    final edge = math.min(view.progress, 1 - view.progress);
    final alpha = (math.min(toChange, edge) * timeline.rideSeconds / 0.25)
        .clamp(0.0, 1.0);
    if (alpha == 0) return;

    final comma = name.indexOf(', ');
    final district = _text(
        comma < 0 ? name : name.substring(0, comma), 24, FontWeight.w800,
        alpha: alpha, maxWidth: 300);
    final city = comma < 0
        ? null
        : _text(name.substring(comma + 2), 16, FontWeight.w500,
            color: _soft, alpha: alpha, maxWidth: 300);
    final (p, _) = view.project(timeline.path.at(view.progress).world);
    final height = district.height + (city?.height ?? 0) + 16;
    final box = Rect.fromLTWH(
      0,
      p.dy - _bikeSize * _bikeGround - 10 - height,
      math.max(district.width, city?.width ?? 0) + 32,
      height,
    ).translate(p.dx - math.max(district.width, city?.width ?? 0) / 2 - 16, 0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(14)),
      Paint()..color = Color.fromRGBO(0, 0, 0, 0.78 * alpha),
    );
    district.paint(
        canvas, Offset(box.center.dx - district.width / 2, box.top + 8));
    city?.paint(
        canvas,
        Offset(box.center.dx - city.width / 2, box.top + 8 + district.height));
  }

  void _shade(Canvas canvas, Rect box, double top, double bottom) {
    canvas.drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.linear(box.topCenter, box.bottomCenter, [
          Color.fromRGBO(0, 0, 0, top),
          Color.fromRGBO(0, 0, 0, bottom),
        ]),
    );
  }

  void _paintWords(Canvas canvas, ReplayView view) {
    const left = 32.0, right = ReplayTimeline.width - 32;
    // Clear of the profile name and buttons Instagram lays over a Story.
    const top = 108.0;
    const brand = Rect.fromLTWH(right - 50, top + 2, 50, 50 * 843 / 901);
    canvas.drawImageRect(logo, _markInLogo, brand,
        Paint()..filterQuality = FilterQuality.medium);
    _text(facts.title, 32, FontWeight.w800,
            maxWidth: right - left - brand.width - 20)
        .paint(canvas, const Offset(left, top));
    _text(facts.date, 18, FontWeight.w400, color: _soft)
        .paint(canvas, const Offset(left, top + 40));

    if (showStats) _paintStats(canvas, view);

    // Both map providers require this on anything that leaves the app.
    final credit = _text('© OpenStreetMap contributors, © CARTO', 14,
        FontWeight.w400,
        color: _soft);
    credit.paint(
        canvas,
        Offset(ReplayTimeline.width - 12 - credit.width,
            ReplayTimeline.height - 12 - credit.height));
  }

  void _paintStats(Canvas canvas, ReplayView view) {
    final unit = facts.unit;
    final here = timeline.path.at(view.progress);
    final total = timeline.path.samples.last.movingSeconds;
    final live = (1 - view.ending * 2.5).clamp(0.0, 1.0);
    if (live > 0) {
      final riding = view.closeness >= 1 && view.progress < 1;
      final share = total <= 0 ? view.progress : here.movingSeconds / total;
      _stats(canvas, live, 44, [
        ('${unit.speed(riding ? here.speedKmh : 0).round()}', unit.speedLabel),
        (
          unit
              .distanceMeters(facts.distanceMeters * here.ridden)
              .toStringAsFixed(1),
          unit.distanceLabel
        ),
        (clock((facts.movingSeconds * share).round()), 'moving time'),
      ]);
    }
    final done = (view.ending * 2 - 1).clamp(0.0, 1.0);
    if (done > 0) {
      _stats(canvas, done, 38, [
        (
          unit.distanceMeters(facts.distanceMeters).toStringAsFixed(1),
          unit.distanceLabel
        ),
        (clock(facts.movingSeconds), 'moving time'),
        ('${unit.speed(facts.averageKmh).round()}', '${unit.speedLabel} average'),
        ('${unit.speed(facts.topKmh).round()}', '${unit.speedLabel} top'),
      ]);
    }
  }

  void _stats(
      Canvas canvas, double alpha, double size, List<(String, String)> stats) {
    final columns = [
      for (final (value, label) in stats)
        (
          _text(value, size, FontWeight.w800, alpha: alpha),
          _text(label, stats.length > 3 ? 16 : 18, FontWeight.w400,
              color: _soft, alpha: alpha),
        ),
    ];
    const room = ReplayTimeline.width - 64;
    // Three keep fixed places so counting up never shifts them; four differ too
    // much in width for that and share out the leftover space.
    final used = columns.fold(
        0.0, (sum, c) => sum + math.max(c.$1.width, c.$2.width));
    final gap = (room - used) / math.max(1, columns.length - 1);
    var x = 32.0;
    for (var i = 0; i < columns.length; i++) {
      final (value, label) = columns[i];
      if (columns.length == 3) x = 32 + i * room / 3;
      final y = ReplayTimeline.height - 60 - label.height;
      label.paint(canvas, Offset(x, y));
      value.paint(canvas, Offset(x, y - value.height + size * 0.08));
      x += math.max(value.width, label.width) + gap;
    }
  }

  /// The mark without the empty border the launcher icon needs around it.
  static const _markInLogo = Rect.fromLTRB(61, 90, 962, 933);

  static const _soft = Color(0xFFD4D4D4);

  static TextPainter _text(String text, double size, FontWeight weight,
          {Color color = Colors.white,
          double alpha = 1,
          double maxWidth = double.infinity}) =>
      TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: size,
            height: 1.15,
            fontWeight: weight,
            color: color.withValues(alpha: alpha),
            fontFeatures: const [ui.FontFeature.tabularFigures()],
            shadows: [
              Shadow(
                  color: Color.fromRGBO(0, 0, 0, 0.7 * alpha),
                  blurRadius: 6,
                  offset: const Offset(0, 1)),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth);

  /// "18:43", or "3:15:03" from an hour up.
  static String clock(int seconds) {
    String two(int n) => n.toString().padLeft(2, '0');
    final m = seconds ~/ 60 % 60, s = two(seconds % 60);
    return seconds >= 3600 ? '${seconds ~/ 3600}:${two(m)}:$s' : '$m:$s';
  }
}
