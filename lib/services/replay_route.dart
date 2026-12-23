import 'package:flutter_map/flutter_map.dart' show Epsg3857;
import 'package:latlong2/latlong.dart';

import '../core/replay_timeline.dart';
import '../data/models/track_point.dart';

/// The recorded track of a ride or a whole trip, ready to be replayed.
class ReplayRoute {
  /// [stintStarts] marks where each stint of a trip after the first begins in
  /// [points].
  ///
  /// Each stint is segmented by itself: judged as one track, a short stint far
  /// from the others would look like a GPS excursion and be thrown away.
  factory ReplayRoute(List<TrackPoint> points,
      {List<int> stintStarts = const []}) {
    final cuts = [0, ...stintStarts, points.length];
    final runs = <List<TrackPoint>>[];
    final starts = <int>[];
    TrackPoint? first, last;
    var count = 0;
    for (var i = 0; i + 1 < cuts.length; i++) {
      if (cuts[i] >= cuts[i + 1]) continue;
      final stint = segmentTrackPoints(points.sublist(cuts[i], cuts[i + 1]));
      if (stint.runs.isEmpty) continue;
      if (count > 0) starts.add(count);
      runs.addAll(stint.runs);
      count += stint.points.length;
      first ??= stint.mainStart;
      last = stint.mainEnd ?? last;
    }
    return ReplayRoute._(runs, starts, first, last);
  }

  ReplayRoute._(this._runs, this._stintStarts, this._first, this._last);

  final List<List<TrackPoint>> _runs;
  final List<int> _stintStarts;

  /// Where the riding really began and ended.
  final TrackPoint? _first, _last;

  static const _crs = Epsg3857();

  late final List<TrackPoint> _points = [for (final run in _runs) ...run];

  late final List<List<ReplayFix>> _fixes = [
    for (final run in _runs)
      [
        for (final p in run)
          (
            world: _crs.latLngToOffset(LatLng(p.latitude, p.longitude), 0),
            speedKmh: p.speedMps * 3.6,
            time: p.timestamp,
          ),
      ],
  ];

  /// The whole way, or null when there is too little track to replay.
  late final ReplayPath? path = ReplayPath.build(_fixes);

  /// The route without the places it began and ended, or null when it is too
  /// short for that.
  late final ReplayTrim? trim = _first == null || _last == null
      ? null
      : ReplayTrim.of(_fixes,
          first: _points.indexOf(_first), last: _points.lastIndexOf(_last));

  /// Every point kept, for a share card.
  ({List<TrackPoint> points, List<int> stintStarts}) get allPoints =>
      (points: _points, stintStarts: _stintStarts);

  /// The points a share card may draw when the start and end are hidden, so the
  /// card does not give away what the video leaves out.
  ({List<TrackPoint> points, List<int> stintStarts}) get trimmedPoints {
    final trim = this.trim;
    if (trim == null) return allPoints;
    return (
      points: _points.sublist(trim.first, trim.last + 1),
      stintStarts: [
        for (final s in _stintStarts)
          if (s > trim.first && s <= trim.last) s - trim.first,
      ],
    );
  }

  /// Where on earth [u] of the whole way is.
  LatLng? placeAt(double u) {
    final path = this.path;
    return path == null ? null : _crs.offsetToLatLng(path.at(u).world, 0);
  }
}
