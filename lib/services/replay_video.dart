import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import '../core/date_format.dart';
import '../core/replay_bike.dart';
import '../core/replay_timeline.dart';
import '../core/units.dart';
import '../data/models/ride.dart';
import '../ui/replay_painter.dart';
import 'geocoding_service.dart';
import 'replay_route.dart';
import 'share_basemap.dart';
import 'share_channel.dart';

/// Where the time went, for judging whether a phone can do this.
class ReplayVideoReport {
  ReplayVideoReport(this.path);
  final String path;
  int frames = 0, tiles = 0, missingTiles = 0;
  final Stopwatch total = Stopwatch(),
      download = Stopwatch(),
      decode = Stopwatch(),
      draw = Stopwatch(),
      read = Stopwatch(),
      encodeWait = Stopwatch();

  @override
  String toString() => 'total ${total.elapsedMilliseconds}ms · '
      '$frames frames · $tiles tiles ($missingTiles missing) · '
      'download ${download.elapsedMilliseconds} · '
      'decode ${decode.elapsedMilliseconds} · draw ${draw.elapsedMilliseconds} · '
      'read ${read.elapsedMilliseconds} · '
      'encoder wait ${encodeWait.elapsedMilliseconds}';
}

/// Everything the rider chose about a replay.
class ReplayOptions {
  const ReplayOptions({
    required this.route,
    required this.bike,
    required this.seconds,
    required this.hideEnds,
    this.showStats = true,
  });

  final ReplayRoute route;
  final ReplayBike bike;
  final int seconds;

  /// Leaves out the places the ride began and ended. No effect on a ride too
  /// short for it, see [ReplayRoute.trim].
  final bool hideEnds;

  final bool showStats;
}

/// Renders a saved ride as an upright MP4: the bike riding its route over a
/// tilted map. Reads the ride, never writes to it.
class ReplayVideo {
  ReplayVideo._();

  static const _channel =
      MethodChannel('id.co.opentrack.throttlepath/replay');

  /// Frames have a channel of their own: they are 8 MB each, and the method
  /// channel's encoding copies them several times over on the UI thread.
  static const _frames = BasicMessageChannel<ByteData>(
      'id.co.opentrack.throttlepath/replay_frames', BinaryCodec());

  /// The host answers with nothing, or with what went wrong.
  static Future<void> _sendFrame(ByteData rgba) async {
    final reply = await _frames.send(rgba);
    if (reply != null && reply.lengthInBytes > 0) {
      throw StateError(utf8.decode(Uint8List.sublistView(reply)));
    }
  }

  /// Looks up the districts [route] passes through. Never throws; without a
  /// connection it gives up quickly and the video simply has no names.
  static Future<ReplayAreas> findAreas(
      Ride ride, ReplayRoute route, bool Function() cancelled) async {
    if (route.path == null) return ReplayAreas.none;
    final count = ReplayAreas.lookupsFor(ride.totalDistanceMeters);
    final names = List<String?>.filled(count, null);
    final clock = Stopwatch()..start();
    var failedInARow = 0;
    for (var i = 0; i < count && !cancelled(); i++) {
      if (failedInARow >= 2 || clock.elapsed > const Duration(seconds: 40)) {
        break;
      }
      // Spaced out: the phone's lookup service refuses bursts.
      if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 400));
      final at = route.placeAt(ReplayAreas.positionOf(i, count))!;
      names[i] = await GeocodingService.placeName(at.latitude, at.longitude);
      failedInARow = names[i] == null ? failedInARow + 1 : 0;
    }
    debugPrint('REPLAY areas $count in ${clock.elapsedMilliseconds}ms, '
        '${names.whereType<String>().length} found');
    return ReplayAreas(names);
  }

  /// How much of the progress is the map download; the rest is the drawing.
  static const double mapShare = 0.15;

  static const int fps = 30;
  static const double _density = 2; // 540x960 logical, 1080x1920 video

  /// Null when the route is too short to replay. The caller disposes the
  /// pictures in it.
  static Future<ReplayPainter?> _painter(Ride ride, SpeedUnit unit,
      ReplayOptions options, ReplayAreas areas) async {
    final trim = options.hideEnds ? options.route.trim : null;
    final path =
        trim == null ? options.route.path : ReplayPath.build(trim.runs);
    if (path == null) return null;
    final started = ride.startTime.toLocal();
    final name = ride.name?.trim() ?? '';
    return ReplayPainter(
      timeline: ReplayTimeline(path, seconds: options.seconds),
      bike: await _asset(options.bike.sheet),
      logo: await _asset('assets/icon/logo_foreground.png'),
      showEnds: trim == null,
      showStats: options.showStats,
      areas: trim == null ? areas : areas.within(trim.from, trim.to),
      // The totals stay those of the whole ride, whatever is hidden.
      facts: ReplayFacts(
        title: name.isNotEmpty
            ? name
            : ride.gpsSource == 'trip'
                ? 'Trip'
                : 'Ride',
        date: '${shortMonth(started.month)} ${started.day}, ${started.year}',
        distanceMeters: ride.totalDistanceMeters,
        movingSeconds: ride.movingSeconds,
        averageKmh: ride.averageSpeedKmh,
        topKmh: ride.maxSpeedKmh,
        unit: unit,
      ),
    );
  }

  /// One picture from the middle of the video, to choose by. Null when the route
  /// is too short to replay.
  static Future<ui.Image?> still({
    required Ride ride,
    required SpeedUnit unit,
    required String urlTemplate,
    required ReplayOptions options,
    required ReplayAreas areas,
  }) async {
    final painter = await _painter(ride, unit, options, areas);
    if (painter == null) return null;
    final tiles = <ReplayTile, ui.Image>{};
    try {
      final view = painter.timeline.midRide;
      final bytes = await _fetch(
          painter.tilesFor(view), urlTemplate, (_) {}, () => false);
      for (final MapEntry(:key, :value) in bytes.entries) {
        if (value != null) tiles[key] = await _decode(value);
      }
      return await _draw(painter, view, tiles, 1);
    } finally {
      for (final image in tiles.values) {
        image.dispose();
      }
      painter.dispose();
    }
  }

  static Future<ui.Image> _draw(ReplayPainter painter, ReplayView view,
      Map<ReplayTile, ui.Image> tiles, double density) async {
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder)..scale(density), view, tiles);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage((ReplayTimeline.width * density).round(),
          (ReplayTimeline.height * density).round());
    } finally {
      picture.dispose();
    }
  }

  /// Finished videos are only kept here for whatever app they were shared to, so
  /// yesterday's go.
  static Future<void> _clearOld(Directory folder) async {
    try {
      final limit = DateTime.now().subtract(const Duration(days: 1));
      await for (final file in folder.list()) {
        if (file is File &&
            file.uri.pathSegments.last.startsWith('replay_') &&
            (await file.lastModified()).isBefore(limit)) {
          await file.delete();
        }
      }
    } catch (_) {
      // Only housekeeping.
    }
  }

  /// Null if [cancelled] turned true, or the ride has too little track.
  /// [onProgress] runs 0 to 1. [onFrame] is lent some of the finished frames to
  /// show; it must clone what it wants to keep.
  static Future<ReplayVideoReport?> render({
    required Ride ride,
    required SpeedUnit unit,
    required String urlTemplate,
    required ReplayOptions options,
    required Future<ReplayAreas> areas,
    required void Function(double) onProgress,
    required void Function(ui.Image) onFrame,
    required bool Function() cancelled,
  }) async {
    final painter = await _painter(ride, unit, options, await areas);
    if (painter == null) return null;
    final timeline = painter.timeline;

    final folder = await ShareChannel.cacheFolder('share_files');
    await _clearOld(folder);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final report = ReplayVideoReport('${folder.path}/replay_$stamp.mp4');
    report.total.start();

    final frames = options.seconds * fps;
    final views = [for (var i = 0; i < frames; i++) timeline.viewAt(i / fps)];
    final decoded = <ReplayTile, ui.Image>{};
    var encoding = false;
    try {
      report.download.start();
      final bytes = await _fetch(
        {for (final v in views) ...painter.tilesFor(v)}.toList(),
        urlTemplate,
        (done) => onProgress(done * mapShare),
        cancelled,
      );
      report.download.stop();
      if (cancelled()) return null;
      report
        ..tiles = bytes.length
        ..missingTiles = bytes.values.where((b) => b == null).length;

      await _channel.invokeMethod<void>('start', {
        'path': report.path,
        'width': (ReplayTimeline.width * _density).round(),
        'height': (ReplayTimeline.height * _density).round(),
        'fps': fps,
        'bitrate': 10000000,
      });
      encoding = true;

      final lastUse = <ReplayTile, int>{};
      Future<void> encoded = Future.value();
      for (var i = 0; i < frames; i++) {
        if (cancelled()) {
          await encoded;
          return null;
        }
        report.decode.start();
        for (final tile in painter.tilesFor(views[i])) {
          lastUse[tile] = i;
          final raw = bytes[tile];
          if (raw != null && !decoded.containsKey(tile)) {
            decoded[tile] = await _decode(raw);
          }
        }
        // Decoded tiles are a megabyte each; keep only those near the camera.
        decoded.removeWhere((tile, image) {
          if (i - lastUse[tile]! < 20) return false;
          image.dispose();
          return true;
        });
        report.decode.stop();

        report.draw.start();
        final image = await _draw(painter, views[i], decoded, _density);
        report.draw.stop();

        report.read.start();
        final data = await image.toByteData();
        // Showing every frame would slow the making of them.
        final show = i % 3 == 0 || i == frames - 1;
        if (show) onFrame(image);
        image.dispose();
        report.read.stop();
        if (data == null) throw StateError('Frame $i could not be read back.');

        // One frame encodes while the next is drawn, never more: each is 8 MB.
        report.encodeWait.start();
        await encoded;
        report.encodeWait.stop();
        encoded = _sendFrame(data);
        // If drawing the next frame throws first, this must not go unhandled.
        encoded.ignore();
        report.frames++;
        if (show) onProgress(mapShare + (1 - mapShare) * (i + 1) / frames);
      }
      await encoded;
      await _channel.invokeMethod<void>('finish');
      encoding = false;
      report.total.stop();
      return report;
    } finally {
      if (encoding) await _channel.invokeMethod<void>('cancel');
      for (final image in decoded.values) {
        image.dispose();
      }
      painter.dispose();
    }
  }

  static Future<ui.Image> _asset(String name) async =>
      _decode((await rootBundle.load(name)).buffer.asUint8List());

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  /// Loads [tiles] a few at a time; one that cannot be had is null.
  static Future<Map<ReplayTile, Uint8List?>> _fetch(
    List<ReplayTile> tiles,
    String urlTemplate,
    void Function(double) onProgress,
    bool Function() cancelled,
  ) async {
    // Double-density tiles: a phone-sized label has to survive a 1080px frame.
    final template = urlTemplate.replaceFirst('{y}.png', '{y}@2x.png');
    final out = <ReplayTile, Uint8List?>{};
    var next = 0;
    Future<void> worker() async {
      while (next < tiles.length && !cancelled()) {
        final i = next++;
        final t = tiles[i];
        final url = template
            .replaceAll('{s}', 'abcd'[i % 4])
            .replaceAll('{z}', '${t.z}')
            .replaceAll('{x}', '${t.x}')
            .replaceAll('{y}', '${t.y}');
        out[t] = await ShareBasemapLoader.cacheThenNetwork(url)
            .timeout(const Duration(seconds: 10), onTimeout: () => null);
        onProgress(out.length / tiles.length);
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) worker()]);
    return out;
  }
}
