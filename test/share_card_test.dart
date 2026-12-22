import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:throttlepath/core/geo.dart';
import 'package:throttlepath/core/track_runs.dart';
import 'package:throttlepath/core/units.dart';
import 'package:throttlepath/data/models/ride.dart';
import 'package:throttlepath/data/models/track_point.dart';
import 'package:throttlepath/services/share_basemap.dart';
import 'package:throttlepath/theme/app_theme.dart';
import 'package:throttlepath/ui/share_card.dart';

/// The share cards had no test at all, which is how three of the four ended up
/// floating their wordmark in the middle of the canvas. These do not judge how a
/// card *looks* — that needs eyes on a real PNG — but they do catch the failures
/// that make one unshippable: a layout that overflows its fixed canvas, or one
/// that throws on a ride with nothing in it.

Future<void> loadInter() async {
  final loader = FontLoader('Inter');
  for (final weight in const [
    'Regular',
    'Medium',
    'SemiBold',
    'Bold',
    'ExtraBold',
  ]) {
    final file = File('assets/fonts/Inter-$weight.ttf');
    if (!file.existsSync()) continue;
    loader.addFont(file.readAsBytes().then((b) => ByteData.view(b.buffer)));
  }
  await loader.load();
}

Ride makeRide({
  String? startPlace = 'Bekasi Barat, Bekasi',
  String? endPlace = 'Jatiasih, Bekasi',
  double meters = 13860,
  double max = 82,
}) =>
    Ride()
      ..id = 1
      ..startTime = DateTime(2026, 8, 3, 18, 17)
      ..endTime = DateTime(2026, 8, 3, 18, 49)
      ..name = 'Evening commute'
      ..startPlace = startPlace
      ..endPlace = endPlace
      ..totalDistanceMeters = meters
      ..durationSeconds = 1953
      ..movingSeconds = 1800
      ..averageSpeedKmh = 26
      ..maxSpeedKmh = max;

/// A short arc of track with a speed profile that rises and falls.
List<TrackPoint> track({int n = 40}) => [
      for (var i = 0; i < n; i++)
        TrackPoint()
          ..latitude = -6.24 + i * 0.001
          ..longitude = 106.99 + (i % 7) * 0.0004
          ..speedMps = (i % 20) * 1.2
          ..timestamp = DateTime(2026, 8, 3, 18, 17).add(Duration(seconds: i * 5))
          ..altitude = 20,
    ];

/// What [rasterise] photographs: the card and nothing around it.
const cardBoundary = ValueKey('card');

/// The card under loose constraints — which is what both real callers give it
/// (the composer's `FittedBox`, the capture's overlay). It sizes itself to
/// [ShareCard.canvasSize], so an overflow here is an overflow in the exported PNG
/// and no third copy of the canvas size lives in this file.
Widget host(
  ShareLayout layout,
  Ride ride,
  List<TrackPoint> points, {
  List<int> stintStarts = const [],
  bool scrim = true,
  ShareBasemap? basemap,
  ThemeData? theme,
}) =>
    MaterialApp(
      theme: theme ?? buildDarkTheme(),
      home: Scaffold(
        body: Center(
          child: RepaintBoundary(
            key: cardBoundary,
            child: ShareCard(
              ride: ride,
              points: points,
              unit: SpeedUnit.kmh,
              layout: layout,
              stintStarts: stintStarts,
              scrim: scrim,
              basemap: basemap,
            ),
          ),
        ),
      ),
    );

/// Decodes the logo before any card is built. Decoding is real async work, which
/// never completes on the test's fake clock — without this a raster holds
/// whatever happened to have loaded.
Future<void> precacheLogo(WidgetTester t) async {
  imageCache.clear();
  imageCache.clearLiveImages();
  await t.pumpWidget(const SizedBox());
  await t.runAsync(() =>
      precacheImage(ShareCard.brandLogo, t.element(find.byType(SizedBox))));
}

/// The pumped card as pixels, at 1×.
Future<Uint8List> rasterise(WidgetTester t, ui.ImageByteFormat format) async {
  final boundary =
      t.renderObject<RenderRepaintBoundary>(find.byKey(cardBoundary));
  final bytes = await t.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: format);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// The two painters a card is built on — the route and the speed trace. Both are
/// private, so they are found by the name of their type.
///
/// Deliberately *not* found by `size == Size.infinite`, which is the very thing
/// under test: a finder keyed on the fix reports "no such widget" when the fix is
/// missing, which is a test that cannot fail for the reason it was written.
Finder fillPainters() => find.byWidgetPredicate((w) =>
    w is CustomPaint &&
    const {'_RoutePainter', '_TracePainter'}
        .contains(w.painter.runtimeType.toString()));

/// Every drawing call a painter made, as (method, arguments).
List<(Symbol, List<dynamic>)> paintCalls(Finder finder) {
  final calls = <(Symbol, List<dynamic>)>[];
  expect(
    finder,
    paints
      ..everything((Symbol method, List<dynamic> arguments) {
        calls.add((method, arguments));
        return true;
      }),
  );
  return calls;
}

/// Bounding box of everything the painter actually drew, in its own coordinates.
Rect? paintedBounds(Finder finder) {
  Rect? box;
  void add(Rect r) => box = box == null ? r : box!.expandToInclude(r);
  for (final (method, args) in paintCalls(finder)) {
    switch (method) {
      case #drawPath:
        add((args[0] as Path).getBounds());
      case #drawLine:
        add(Rect.fromPoints(args[0] as Offset, args[1] as Offset));
      case #drawCircle:
        add(Rect.fromCircle(
            center: args[0] as Offset, radius: args[1] as double));
    }
  }
  return box;
}

/// A ride whose GPS went dark mid-way and came back 40 km down the road — a
/// train tunnel, a car park, a stale-ephemeris reacquisition. The engine already
/// refuses to count that leap, so nothing re-deriving geometry from these points
/// may count it either.
List<TrackPoint> blackoutTrack() {
  final out = <TrackPoint>[];
  var clock = DateTime(2026, 8, 3, 18, 17);
  void leg(double lat0, int n) {
    for (var i = 0; i < n; i++) {
      out.add(TrackPoint()
        ..latitude = lat0 + i * 0.0002 // ~22 m apart
        ..longitude = 106.99
        // Ramps from a standstill, so the *start* of the ride is unmistakably
        // the slow part — which is what the left edge of the card should show.
        ..speedMps = i * 25.0 / (n - 1)
        ..timestamp = clock
        ..altitude = 20);
      clock = clock.add(const Duration(seconds: 5));
    }
  }

  leg(-6.24, 30);
  clock = clock.add(const Duration(minutes: 10)); // the blackout
  leg(-5.88, 30); // ~40 km north
  return out;
}

/// Every run of text the card actually hands to the engine, as
/// (colour, shadows) — read off the *resolved* spans, not the source styles.
///
/// This has to come from each `Text`'s own resolved span. `Text` merges
/// `DefaultTextStyle` itself when it builds its `RichText`, so if that ancestor
/// ever carries a shadow again, a style merely omitting `shadows:` inherits it
/// and looks untouched. Resolving `DefaultTextStyle.of()` from the card's context
/// instead would report the ancestor's value for every line and pass whatever the
/// styles happened to say — a test that cannot fail for the reason it was
/// written.
List<({int color, List<Shadow> shadows})> textRuns(WidgetTester t) {
  final out = <({int color, List<Shadow> shadows})>[];
  void walk(InlineSpan span) {
    if (span is! TextSpan) return;
    final color = span.style?.color;
    if (color != null && (span.text?.isNotEmpty ?? false)) {
      out.add((color: color.toARGB32(), shadows: span.style?.shadows ?? const []));
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child);
    }
  }

  for (final rich in t.widgetList<RichText>(find.byType(RichText))) {
    walk(rich.text);
  }
  return out;
}

void main() {
  setUpAll(loadInter);

  testWidgets('the card carries its own canvas, and it is square', (t) async {
    // The composer preview and the off-screen capture both used to wrap the card
    // in their own `SizedBox(360, 640)`. Three copies of one number is three
    // chances for the exported PNG to be a different shape from the one the rider
    // swiped to — so the card owns it and the callers hand it loose constraints.
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(), track()));
      await t.pumpAndSettle();
      expect(t.getSize(find.byType(ShareCard)), ShareCard.canvasSize,
          reason: '${layout.title} did not size itself');
    }
    expect(ShareCard.canvasSize.width, ShareCard.canvasSize.height,
        reason: 'a sticker is placed by hand — square is the shape that '
            'survives a Story, a feed post and a chat thumbnail alike');
  });

  testWidgets('every layout renders on the real canvas without overflowing',
      (t) async {
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(), track()));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '${layout.title} overflowed');
    }
  });

  testWidgets('every layout signs itself once, at the foot', (t) async {
    // The wordmark used to be a 46dp logo mid-column, which is what made it look
    // like it was floating (spec 9.1). It is now pinned to each card's bottom
    // edge — asserted as "in the lower third", which is the property that matters
    // and does not break every time a layout is retuned.
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(), track()));
      await t.pumpAndSettle();
      final mark = find.text('THROTTLEPATH');
      expect(mark, findsOneWidget, reason: '${layout.title} has no wordmark');
      final card = t.getRect(find.byType(ShareCard));
      final y = t.getCenter(mark).dy - card.top;
      expect(y, greaterThan(ShareCard.canvasSize.height * 0.66),
          reason: '${layout.title} floats its wordmark at ${y.round()}dp');

      // Centred, which is what stopped Split reading as floating: its stats sit
      // bottom-right and the mark sat bottom-left under the route, signing
      // nothing. Measured across the whole mark — the logo's left edge to the
      // last letter — since that pair is what the eye centres.
      final markLeft = t.getTopLeft(find.byType(Image)).dx;
      final markRight = t.getBottomRight(mark).dx;
      expect((markLeft + markRight) / 2, closeTo(card.center.dx, 1),
          reason: '${layout.title} signs itself off-centre');
    }
  });

  testWidgets('labels are light grey and the signature recessive, everywhere',
      (t) async {
    // The labels are the same words on all six styles, so their colour is part of
    // what makes six layouts read as one app's cards.
    //
    // Everything at 11sp or under: the stat labels, the Trace header, the
    // colour-scale ends, `RIDE LOG`, the wordmark and the map credit. The 12sp
    // dates and durations are checked beside them. The threshold tracks
    // `_labelStyle`; it moved 9 -> 11 when the card's type was scaled up, and the
    // timestamp moved with it to stay just above.
    const white = Color(0xFFFFFFFF);
    const light = Color(0xFFD4D4D4);
    const muted = Color(0xFF8C8C8C);
    final points = track();
    // No tiles: the credit follows the basemap, not the imagery in it.
    final basemap = ShareBasemap(
      zoom: 15,
      crop: ShareBasemapLoader.cropFor(
          [for (final p in points) LatLng(p.latitude, p.longitude)], 15),
      tiles: const [],
    );
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(), points, basemap: basemap));
      await t.pumpAndSettle();
      var captions = 0;
      for (final text in t.widgetList<Text>(find.byType(Text))) {
        final size = text.style?.fontSize;
        if (size == 12) {
          expect(text.style?.color, light,
              reason: '${layout.title} dates itself "${text.data}" in '
                  '${text.style?.color}');
        }
        if (size == null || size > 11) continue;
        captions++;
        final expected = switch (text.data) {
          'RIDE LOG' => white,
          'THROTTLEPATH' => muted,
          '© OPENSTREETMAP · CARTO' => muted.withValues(alpha: 0.85),
          _ => light,
        };
        expect(text.style?.color, expected,
            reason: '${layout.title} writes "${text.data}" in '
                '${text.style?.color}');
      }
      expect(captions, greaterThan(0),
          reason: '${layout.title} has no captions to check — the finder has '
              'stopped matching anything');
      expect(find.text('© OPENSTREETMAP · CARTO'),
          layout == ShareLayout.trace ? findsNothing : findsOneWidget);
      expect(t.widget<Image>(find.byType(Image)).color, muted,
          reason: '${layout.title} leaves the logo its own colour');
    }
  });

  testWidgets('no layout paints max speed in danger red', (t) async {
    // Spec 9.5: red is for the analysis screens. On a card with one hero it was
    // a second thing shouting.
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(), track()));
      await t.pumpAndSettle();
      for (final text in t.widgetList<Text>(find.byType(Text))) {
        expect(text.style?.color, isNot(AppPalette.dark.danger),
            reason: '${layout.title} still paints something danger red');
      }
    }
  });

  testWidgets('a ride with no places still renders the ticket', (t) async {
    // The Ticket layout is the only one that reads `startPlace`/`endPlace`, and
    // both are null on every ride recorded offline.
    await t.pumpWidget(host(
      ShareLayout.ticket,
      makeRide(startPlace: null, endPlace: null),
      track(),
    ));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('End'), findsOneWidget);
  });

  testWidgets('a standstill recording does not divide by its own zero span',
      (t) async {
    // Every fix at the same place at zero speed: the route has no extent to scale
    // to and the trace has no peak to normalise against.
    final parked = [
      for (var i = 0; i < 6; i++)
        TrackPoint()
          ..latitude = -6.24
          ..longitude = 106.99
          ..speedMps = 0
          ..timestamp = DateTime(2026, 8, 3, 18, 17)
          ..altitude = 20,
    ];
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(meters: 4, max: 0), parked));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '${layout.title} threw');
    }
  });

  group('the painters get a box with two real dimensions', () {
    // QA 7.9, 7.11 and 7.12 were one bug. A childless `CustomPaint` with no
    // `size` resolves through `constraints.constrain(Size.zero)` —
    // `constraints.smallest` — and `Expanded` tightens only the *main* axis, so
    // the cross axis collapsed to nothing. The route painted into a box 0dp on
    // one side; the trace mapped every x to 0 and drew one vertical line. The one
    // layout that escaped it, Full bleed, did so by accident (a
    // `Stack(fit: StackFit.expand)` hands down tight constraints) and has since
    // been deleted, so there is no longer any exemption below.

    /// The canvas the cards are captured at. Assertions below are fractions of
    /// it, not dp, so a retune of the canvas cannot quietly weaken them.
    const canvas = ShareCard.canvasSize;

    testWidgets('no layout paints into a zero-width or zero-height box',
        (t) async {
      for (final layout in ShareLayout.values) {
        await t.pumpWidget(host(layout, makeRide(), track()));
        await t.pumpAndSettle();

        final painters = fillPainters();
        expect(painters, findsOneWidget,
            reason: '${layout.title} draws no route or trace at all');
        final size = t.getSize(painters.first);
        // Pre-fix, every layout but the since-deleted Full bleed measured 0 on
        // one side.
        expect(size.shortestSide, greaterThan(canvas.shortestSide * 0.15),
            reason: '${layout.title} paints into $size');
      }
    });

    testWidgets('every layout draws inside the box it was given', (t) async {
      for (final layout in ShareLayout.values) {
        await t.pumpWidget(host(layout, makeRide(), track()));
        await t.pumpAndSettle();

        final box = t.getSize(fillPainters().first);
        final drawn = paintedBounds(fillPainters());
        expect(drawn, isNotNull, reason: '${layout.title} painted nothing');

        // Normalising against a zero-height box put the route's own 10dp inset
        // *outside* it — the shape was drawn from y = -10, over the text above.
        expect(drawn!.top, greaterThan(-1), reason: '${layout.title}: $drawn');
        expect(drawn.left, greaterThan(-1), reason: '${layout.title}: $drawn');
        expect(drawn.bottom, lessThan(box.height + 1),
            reason: '${layout.title}: $drawn in $box');
        expect(drawn.right, lessThan(box.width + 1),
            reason: '${layout.title}: $drawn in $box');

        // And uses it. A route keeps its aspect ratio, so only the fitted axis
        // fills — but one of them must.
        final fill = math.max(
          drawn.width / box.width,
          drawn.height / box.height,
        );
        expect(fill, greaterThan(0.6),
            reason: '${layout.title} fills only ${(fill * 100).round()}% of '
                'its longest axis');
      }
    });
  });

  group('the route never draws across a dead zone', () {
    /// Just the route painter — the Speed card also carries a scale beside the
    /// map, and a finder that swept up every painter would average it in.
    Finder routePainter() => find.byWidgetPredicate((w) =>
        w is CustomPaint && w.painter.runtimeType.toString() == '_RoutePainter');

    /// The vertical extent of the single tallest thing the painter drew, as a
    /// fraction of the box — strokes and straight segments alike.
    ///
    /// Bridging shows up here and almost nowhere else: both legs get drawn either
    /// way, so the *bounds of everything* are identical whether or not the dead
    /// zone was joined. What changes is whether any one primitive spans it.
    double tallestPrimitive(Finder finder, Size box) {
      var tallest = 0.0;
      for (final (method, args) in paintCalls(finder)) {
        switch (method) {
          case #drawPath:
            tallest = math.max(tallest, (args[0] as Path).getBounds().height);
          case #drawLine:
            tallest = math.max(
                tallest, ((args[0] as Offset).dy - (args[1] as Offset).dy).abs());
        }
      }
      return tallest / box.height;
    }

    // Both flavours of the same painter: four cards stroke a flat white path per
    // run, the Speed card draws every fix-to-fix segment individually. A bridge
    // would be one enormous path in the first and one enormous line in the second.
    for (final layout in const [
      ShareLayout.split,
      ShareLayout.stacked,
      ShareLayout.statsTop,
      ShareLayout.speed,
      ShareLayout.ticket,
    ]) {
      testWidgets('${layout.title} leaves the blackout unjoined', (t) async {
        final points = blackoutTrack();
        await t.pumpWidget(host(layout, makeRide(), points));
        await t.pumpAndSettle();

        final box = t.getSize(routePainter().first);

        // Guard the fixture before trusting what it proves. Both legs have to be
        // on the card and far apart, or "nothing spans the gap" would pass simply
        // because there was no gap to span.
        final drawn = paintedBounds(routePainter())!;
        expect(drawn.height / box.height, greaterThan(0.7),
            reason: 'the two legs are not far apart on this card, so the '
                'assertion below cannot mean what it says');

        expect(tallestPrimitive(routePainter(), box), lessThan(0.25),
            reason: 'something is drawn straight across the dead zone — the '
                '40 km the write path spent three guards refusing to count');
      });
    }

    testWidgets('a blackout is a break, not a turnaround', (t) async {
      // The grey dot says "the rider stopped here and set off again". A dead zone
      // is the opposite claim, so it breaks the line and stays unmarked.
      //
      // Compared as a packed int, not against a `Color` literal: a `Paint`'s colour
      // round-trips through float components, so `paint.color == Color(0xFFD4D4D4)`
      // is false for a paint that is unmistakably 0xFFD4D4D4.
      int greyDots(Finder f) => paintCalls(f)
          .where((c) =>
              c.$1 == #drawCircle &&
              (c.$2[2] as Paint).color.toARGB32() == 0xFFD4D4D4 &&
              (c.$2[2] as Paint).style == PaintingStyle.fill)
          .length;

      await t.pumpWidget(host(ShareLayout.stacked, makeRide(), blackoutTrack()));
      await t.pumpAndSettle();
      expect(greyDots(routePainter()), 0,
          reason: 'a lost signal was marked as a place the ride visited');

      // The same track handed in as two stints *is* a turnaround, and still says so.
      await t.pumpWidget(host(ShareLayout.stacked, makeRide(), blackoutTrack(),
          stintStarts: const [30]));
      await t.pumpAndSettle();
      expect(greyDots(routePainter()), 1,
          reason: 'a real stint join lost its turnaround dot');
    });
  });

  testWidgets('the trace spreads a blacked-out ride across the whole card',
      (t) async {
    // `_TracePainter` used to roll its own equirectangular accumulator over the
    // flattened point list, so a blackout the write path refused to count still
    // contributed one enormous phantom leg to the x axis — crushing the entire
    // real ride into a band at the left edge.
    final points = blackoutTrack();

    // Guard the fixture before trusting what it proves: if the phantom leg ever
    // stopped dominating, the assertion below would pass for the wrong reason.
    final ridden = cumulativeMeters(points, fixOf: trackPointFix).last;
    var naive = 0.0;
    for (var i = 1; i < points.length; i++) {
      naive += haversineMeters(points[i - 1].latitude, points[i - 1].longitude,
          points[i].latitude, points[i].longitude);
    }
    expect(naive / ridden, greaterThan(10),
        reason: 'the fixture no longer has a dominating phantom leg');

    await t.pumpWidget(host(ShareLayout.trace, makeRide(), points));
    await t.pumpAndSettle();

    final box = t.getSize(fillPainters().first);
    // The filled area under the curve, which `Path.contains` can be asked about
    // directly — no pixels, no image decode.
    final area = paintCalls(fillPainters())
        .firstWhere((c) =>
            c.$1 == #drawPath &&
            (c.$2[1] as Paint).style == PaintingStyle.fill)
        .$2[0] as Path;

    // How high the ink reaches inside the leftmost 5% of the card. Both legs
    // start from a standstill and ramp to 25 m/s, so with a true axis this strip
    // holds only the opening crawl. With the phantom leg it held the whole first
    // leg, peak included.
    var reach = 0.0;
    for (var i = 0; i <= 20; i++) {
      final x = box.width * 0.05 * i / 20;
      for (var j = 0; j <= 60; j++) {
        final y = box.height * j / 60;
        if (area.contains(Offset(x, y))) {
          reach = math.max(reach, 1 - y / box.height);
          break; // scanning downward, the first hit is the highest ink
        }
      }
    }
    expect(reach, lessThan(0.5),
        reason: 'the first 5% of the card reaches ${(reach * 100).round()}% of '
            'its height — the ride is banded at the left edge');
  });

  group('pace, back on the Split card', () {
    testWidgets('reads against the ride’s own moving time and distance',
        (t) async {
      // 1800 s moving over 13.86 km → 129.87 s/km.
      await t.pumpWidget(host(ShareLayout.split, makeRide(), track()));
      await t.pumpAndSettle();
      expect(find.text('PACE'), findsOneWidget);
      expect(find.text('2:10 /km'), findsOneWidget);
    });

    testWidgets('a ride that went nowhere says so instead of dividing by it',
        (t) async {
      // The sentinel exists because a card is shared, and `Infinity /km` is the
      // kind of thing that gets screenshotted.
      await t.pumpWidget(
          host(ShareLayout.split, makeRide(meters: 0), track()));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('--:-- /km'), findsOneWidget);
    });

    testWidgets('no other layout grew a sixth stat', (t) async {
      // Spec 9.4's real objection was crowding, and it applies to the cards that
      // report three or four numbers in a horizontal band — not to a vertical
      // column of quiet rows.
      for (final layout in ShareLayout.values) {
        if (layout == ShareLayout.split) continue;
        await t.pumpWidget(host(layout, makeRide(), track()));
        await t.pumpAndSettle();
        expect(find.text('PACE'), findsNothing,
            reason: '${layout.title} picked up a pace stat');
      }
    });
  });

  testWidgets('a multi-stint trip draws every stint in the one colour',
      (t) async {
    // Inside the app a trip's stints cycle six hues and the Trip screen prints a
    // legend saying which is which. A share card has no legend and is looked at
    // for a second by someone who wasn't on the ride, so the palette only said
    // "this is several things" about a card whose whole claim is one ride.
    //
    // The line is told apart from the glow by the glow having a mask filter,
    // not by its stroke width: pinning the number here made a test named after
    // the stint palette fail when the route was thinned, which reports the
    // wrong thing about the wrong change.
    List<Color> routeLines() => [
          for (final (method, args) in paintCalls(fillPainters()))
            if (method == #drawPath &&
                (args[1] as Paint).style == PaintingStyle.stroke &&
                (args[1] as Paint).maskFilter == null)
              (args[1] as Paint).color,
        ];

    await t.pumpWidget(host(ShareLayout.split, makeRide(), track()));
    await t.pumpAndSettle();
    final plain = routeLines();
    expect(plain, hasLength(1), reason: 'a plain ride is one polyline');

    await t.pumpWidget(host(ShareLayout.split, makeRide(), track(),
        stintStarts: const [14, 27]));
    await t.pumpAndSettle();
    final trip = routeLines();

    // Still three separate polylines — that is what keeps a straight line from
    // being drawn across either join — but all of them the plain ride's colour.
    expect(trip, hasLength(3), reason: 'the stints stopped being segmented');
    expect(trip.toSet(), plain.toSet(),
        reason: 'the stints are colour-coded again: $trip');
  });

  testWidgets('no text carries a drop shadow, in either backdrop', (t) async {
    // Legibility over an arbitrary photo is the scrim's job now. Glyph shadows
    // used to do it and did it worse — they thicken 11sp type, muddy its colour,
    // and could never help the route line, which had nothing behind it either.
    //
    // Worth pinning because a shadow is easy to reintroduce by accident: the card
    // wrapped everything in a `DefaultTextStyle`, and while *that* carried one,
    // any style merely omitting `shadows:` inherited it. Reading the resolved
    // spans is what catches that; reading the source styles would not.
    for (final layout in ShareLayout.values) {
      for (final scrim in const [true, false]) {
        await t.pumpWidget(host(layout, makeRide(), track(), scrim: scrim));
        await t.pumpAndSettle();

        final runs = textRuns(t);
        expect(runs, isNotEmpty, reason: '${layout.title} rendered no text');
        for (final run in runs) {
          expect(run.shadows, isEmpty,
              reason: '${layout.title} (scrim: $scrim) draws '
                  '0x${run.color.toRadixString(16)} with a shadow');
        }
      }
    }
  });

  testWidgets('the backdrop is solid black edge to edge, or not there at all',
      (t) async {
    const side = 360;
    // Byte offsets of the four corners and four edge midpoints.
    final edge = [
      for (final (x, y) in const [
        (0, 0),
        (side - 1, 0),
        (0, side - 1),
        (side - 1, side - 1),
        (side ~/ 2, 0),
        (0, side ~/ 2),
        (side - 1, side ~/ 2),
        (side ~/ 2, side - 1),
      ])
        (y * side + x) * 4,
    ];
    await precacheLogo(t);
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(), track()));
      await t.pumpAndSettle();
      final solid = await rasterise(t, ui.ImageByteFormat.rawRgba);
      expect(solid.length, side * side * 4);
      for (final i in edge) {
        expect(solid.sublist(i, i + 4), [0, 0, 0, 255],
            reason: '${layout.title} is not black at byte $i');
      }
      var seeThrough = 0;
      for (var i = 3; i < solid.length; i += 4) {
        if (solid[i] != 255) seeThrough++;
      }
      expect(seeThrough, 0,
          reason: '${layout.title} lets the photo through its backdrop');

      await t.pumpWidget(host(layout, makeRide(), track(), scrim: false));
      await t.pumpAndSettle();
      final clear = await rasterise(t, ui.ImageByteFormat.rawRgba);
      for (final i in edge) {
        expect(clear[i + 3], 0,
            reason: '${layout.title} paints a backdrop with the switch off');
      }
    }
  });

  testWidgets('the start marker is hollow and the finish solid white',
      (t) async {
    const black = 0xFF000000;
    const white = 0xFFFFFFFF;
    for (final layout in ShareLayout.values) {
      if (layout == ShareLayout.trace) continue; // no map, no markers
      await t.pumpWidget(host(layout, makeRide(), track()));
      await t.pumpAndSettle();

      final circles = [
        for (final (method, args) in paintCalls(fillPainters()))
          if (method == #drawCircle)
            (at: args[0] as Offset, paint: args[2] as Paint),
      ];
      expect(
        [for (final c in circles) (c.paint.color.toARGB32(), c.paint.style)],
        [
          (black, PaintingStyle.fill), // start: black centre …
          (white, PaintingStyle.stroke), // … in a white ring
          (white, PaintingStyle.fill), // finish: solid white …
          (black, PaintingStyle.stroke), // … outlined
        ],
        reason: '${layout.title} marks its ends differently',
      );
      expect(circles[1].at, circles[0].at);
      expect(circles[3].at, circles[2].at);
      // The track runs north, so the start sits below the finish.
      expect(circles[0].at.dy, greaterThan(circles[2].at.dy),
          reason: '${layout.title} has its ends the wrong way round');
    }
  });

  testWidgets('every layout exports the same pixels under either app theme',
      (t) async {
    await precacheLogo(t);
    for (final layout in ShareLayout.values) {
      final exports = <Uint8List>[];
      for (final theme in [buildDarkTheme(), buildLightTheme()]) {
        await t.pumpWidget(host(layout, makeRide(), track(),
            stintStarts: const [14], theme: theme));
        await t.pumpAndSettle();
        // Guard the fixture: the theme really changed, and the logo really drew.
        expect(AppColors.of(t.element(find.byType(ShareCard))).brightness,
            theme.brightness);
        expect(t.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
        exports.add(await rasterise(t, ui.ImageByteFormat.png));
      }
      expect(listEquals(exports[0], exports[1]), isTrue,
          reason: '${layout.title} follows the app theme');
    }
  });

  testWidgets('only the speed map carries a hue', (t) async {
    bool neutral(Color color) {
      final argb = color.toARGB32();
      final r = (argb >> 16) & 0xFF;
      return r == (argb >> 8) & 0xFF && r == argb & 0xFF;
    }

    for (final layout in ShareLayout.values) {
      if (layout == ShareLayout.speed) continue;
      // A trip for the turnaround dot, then the lone dot of a one-fix track.
      for (final (points, stintStarts) in [
        (track(), const [14]),
        (track(n: 1), const <int>[]),
      ]) {
        await t.pumpWidget(
            host(layout, makeRide(), points, stintStarts: stintStarts));
        await t.pumpAndSettle();

        for (final run in textRuns(t)) {
          expect(neutral(Color(run.color)), isTrue,
              reason: '${layout.title} writes in '
                  '0x${run.color.toRadixString(16)}');
        }
        for (final (method, args) in paintCalls(fillPainters())) {
          for (final paint in args.whereType<Paint>()) {
            expect(neutral(paint.color), isTrue,
                reason: '${layout.title} calls $method with ${paint.color}');
          }
        }
      }
    }
  });

  testWidgets('the speed scale keeps its top label on one line', (t) async {
    for (final max in [54.0, 128.0]) {
      await t.pumpWidget(host(ShareLayout.speed, makeRide(max: max), track()));
      await t.pump();
      // The hero prints the same number, so take the one in the scale's column.
      final scale = find.ancestor(
          of: find.text('0'), matching: find.byType(Column)).first;
      double height(String s) => t
          .getSize(find.descendant(of: scale, matching: find.text(s)))
          .height;
      expect(height('${max.round()}'), height('0'), reason: '$max wrapped');
    }
  });

  testWidgets('a single-point track renders every layout', (t) async {
    final one = [
      TrackPoint()
        ..latitude = -6.24
        ..longitude = 106.99
        ..speedMps = 3
        ..timestamp = DateTime(2026, 8, 3, 18, 17)
        ..altitude = 20,
    ];
    for (final layout in ShareLayout.values) {
      await t.pumpWidget(host(layout, makeRide(), one));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '${layout.title} threw');
    }
  });
}
