import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/replay_bike.dart';
import '../core/replay_timeline.dart';
import '../core/units.dart';
import '../data/models/ride.dart';
import '../data/models/track_point.dart';
import '../services/replay_route.dart';
import '../services/replay_video.dart';
import '../services/settings_service.dart';
import '../theme/app_theme.dart';
import 'tracking_map_screen.dart' show basemapUrl;

/// What the rider has chosen about the replay video so far. Outlives the panel,
/// so going to the image card and back loses nothing.
class ReplayChoice {
  ReplayChoice({required this.ride, required this.route})
      : seconds = ride.totalDistanceMeters > _longRide
            ? 30
            : ReplayTimeline.defaultSeconds;

  /// Beyond this a 15-second video is too hurried to follow.
  static const double _longRide = 60000;

  final Ride ride;
  final ReplayRoute route;

  int seconds;
  ReplayBike bike = ReplayBike.roadster;
  bool hideEnds = true;
  bool cardOnTop = false;

  bool _cancelled = false;

  /// Started straight away, so the names are usually in before they are needed.
  late final Future<ReplayAreas> areas =
      ReplayVideo.findAreas(ride, route, () => _cancelled);

  late final Future<void> _saved = _loadSaved();

  Future<void> _loadSaved() async {
    final settings = SettingsService.instance;
    bike = await settings.loadReplayBike();
    hideEnds = await settings.loadReplayHideEnds();
  }

  /// Stops looking up place names; for when no video will be made.
  void cancel() => _cancelled = true;

  bool get hiding => hideEnds && route.trim != null;

  /// The points the card on top may draw.
  ({List<TrackPoint> points, List<int> stintStarts}) get cardPoints =>
      hiding ? route.trimmedPoints : route.allPoints;

  ReplayOptions optionsFor({required bool cardOnTop}) => ReplayOptions(
        route: route,
        bike: bike,
        seconds: seconds,
        hideEnds: hideEnds,
        // The card has the numbers already.
        showStats: !cardOnTop,
      );
}

/// The replay side of the share sheet: a picture from the video, the bikes, and
/// the video's settings.
class ReplaySharePanel extends StatefulWidget {
  const ReplaySharePanel({
    super.key,
    required this.choice,
    required this.unit,
    required this.height,
    required this.cardBuilder,
  });

  final ReplayChoice choice;
  final SpeedUnit unit;

  /// Of the picture; the bikes beside it are as tall together.
  final double height;

  /// The share card as currently styled, drawing only the points given.
  final Widget Function(List<TrackPoint> points, List<int> stintStarts)
      cardBuilder;

  @override
  State<ReplaySharePanel> createState() => _ReplaySharePanelState();
}

class _ReplaySharePanelState extends State<ReplaySharePanel> {
  ui.Image? _still;
  bool _drawing = false, _stale = false, _failed = false;
  ReplayAreas _areas = ReplayAreas.none;

  ReplayChoice get _choice => widget.choice;

  @override
  void initState() {
    super.initState();
    _choice._saved.then((_) {
      if (!mounted) return;
      setState(() {});
      _redraw();
    });
    _choice.areas.then((areas) {
      if (!mounted) return;
      _areas = areas;
      _redraw();
    });
  }

  @override
  void dispose() {
    _still?.dispose();
    super.dispose();
  }

  /// One at a time; a change made meanwhile is drawn right after.
  Future<void> _redraw() async {
    if (_drawing) {
      _stale = true;
      return;
    }
    _drawing = true;
    do {
      _stale = false;
      ui.Image? image;
      try {
        image = await ReplayVideo.still(
          ride: _choice.ride,
          unit: widget.unit,
          urlTemplate: basemapUrl(true),
          options: _choice.optionsFor(cardOnTop: _choice.cardOnTop),
          areas: _areas,
        );
      } catch (e) {
        debugPrint('REPLAY preview $e');
      }
      if (!mounted) {
        image?.dispose();
        return;
      }
      final old = _still;
      setState(() {
        _still = image;
        _failed = image == null;
      });
      old?.dispose();
    } while (_stale);
    _drawing = false;
  }

  void _change(VoidCallback change) {
    setState(change);
    _redraw();
  }

  String get _hidingNote {
    final trim = _choice.route.trim;
    if (trim == null) return 'This ride is too short to hide them';
    if (!_choice.hideEnds) return 'Shows where the ride starts and ends';
    final meters = trim.meters.round();
    return trim.meters < ReplayTrim.fullMeters
        ? 'Short ride: leaves out $meters m around each'
        : 'Leaves out $meters m around each';
  }

  @override
  Widget build(BuildContext context) {
    final cx = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        children: [
          SizedBox(
            height: widget.height,
            child: Row(
              children: [
                AspectRatio(
                  aspectRatio: ReplayTimeline.width / ReplayTimeline.height,
                  child: _picture(cx),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    children: [
                      for (final bike in ReplayBike.values) ...[
                        if (bike != ReplayBike.values.first)
                          const SizedBox(height: 8),
                        Expanded(child: _bikeTile(cx, bike)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Text('Length', style: _title(cx)),
                Expanded(
                  child: Slider(
                    value: _choice.seconds.toDouble(),
                    min: ReplayTimeline.minSeconds.toDouble(),
                    max: ReplayTimeline.maxSeconds.toDouble(),
                    divisions:
                        ReplayTimeline.maxSeconds - ReplayTimeline.minSeconds,
                    inactiveColor: cx.textBright.withValues(alpha: 0.35),
                    semanticFormatterCallback: (v) => '${v.round()} seconds',
                    // Not redrawn: a longer video looks the same halfway.
                    onChanged: (v) =>
                        setState(() => _choice.seconds = v.round()),
                  ),
                ),
                SizedBox(
                  width: 46,
                  child: Text(
                    '${_choice.seconds} sec',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    softWrap: false,
                    style: _title(cx),
                  ),
                ),
              ],
            ),
          ),
          _switchRow(
            cx,
            title: 'Hide start and end',
            note: _hidingNote,
            value: _choice.hiding,
            onChanged: _choice.route.trim == null
                ? null
                : (hide) {
                    _change(() => _choice.hideEnds = hide);
                    SettingsService.instance.saveReplayHideEnds(hide);
                  },
          ),
          _switchRow(
            cx,
            title: 'Share card on top',
            note: 'A sticker you can move, Instagram only',
            value: _choice.cardOnTop,
            onChanged: (on) => _change(() => _choice.cardOnTop = on),
          ),
        ],
      ),
    );
  }

  static TextStyle _title(AppPalette cx) => TextStyle(
        color: cx.textBright,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      );

  Widget _picture(AppPalette cx) {
    final still = _still;
    final card = _choice.cardPoints;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (still != null)
              Semantics(
                image: true,
                label: 'A picture from the video',
                child: RawImage(image: still, fit: BoxFit.cover),
              )
            else
              Center(
                child: _failed
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          'Too little track to replay',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: cx.textDim, fontSize: kMinFontSize),
                        ),
                      )
                    : SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(
                            color: cx.accentInk, strokeWidth: 2),
                      ),
              ),
            if (still != null && _choice.cardOnTop)
              Align(
                alignment: const Alignment(0, 0.72),
                child: FractionallySizedBox(
                  widthFactor: 0.56,
                  child: Transform.rotate(
                    angle: -3 * math.pi / 180,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: FittedBox(
                        child:
                            widget.cardBuilder(card.points, card.stintStarts),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bikeTile(AppPalette cx, ReplayBike bike) {
    final selected = bike == _choice.bike;
    return Semantics(
      button: true,
      selected: selected,
      label: bike.label,
      child: ExcludeSemantics(
        child: Material(
          color: cx.surface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: selected
                ? null
                : () {
                    _change(() => _choice.bike = bike);
                    SettingsService.instance.saveReplayBike(bike);
                  },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: selected ? cx.accent : cx.border,
                    width: selected ? 2 : 1),
              ),
              child: Row(
                children: [
                  Flexible(
                    flex: 5,
                    child: Center(child: Image.asset(bike.thumbnail)),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 6,
                    fit: FlexFit.tight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        bike.label,
                        style: TextStyle(
                          color: cx.textBright,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _switchRow(
    AppPalette cx, {
    required String title,
    required String note,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) =>
      MergeSemantics(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: _title(cx)),
                  Text(
                    note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: cx.textTertiary, fontSize: kMinFontSize),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              value: value,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged,
            ),
          ],
        ),
      );
}
