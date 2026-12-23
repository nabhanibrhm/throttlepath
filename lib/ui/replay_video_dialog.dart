import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/replay_timeline.dart';
import '../core/units.dart';
import '../data/models/ride.dart';
import '../services/replay_video.dart';
import '../services/ride_share.dart';
import '../services/share_channel.dart';
import 'tracking_map_screen.dart' show basemapUrl;

/// Where a finished video goes.
enum ReplayDestination { instagram, gallery, more }

enum _Step { making, done, failed }

/// Shows a replay video being drawn, sends it where the rider asked, and then
/// still offers to share or save it.
class ReplayVideoDialog extends StatefulWidget {
  const ReplayVideoDialog({
    super.key,
    required this.ride,
    required this.unit,
    required this.options,
    required this.areas,
    required this.then,
    this.cardPath,
  });

  final Ride ride;
  final SpeedUnit unit;
  final ReplayOptions options;
  final Future<ReplayAreas> areas;
  final ReplayDestination then;

  /// The share card to lay on top in Instagram, if wanted.
  final String? cardPath;

  @override
  State<ReplayVideoDialog> createState() => _ReplayVideoDialogState();
}

class _ReplayVideoDialogState extends State<ReplayVideoDialog> {
  _Step _step = _Step.making;
  double _progress = 0;
  final _clock = Stopwatch();
  ui.Image? _frame;
  String? _path;
  String _message = '';
  bool _busy = false, _saved = false, _closed = false;

  @override
  void initState() {
    super.initState();
    _make();
  }

  @override
  void dispose() {
    _closed = true;
    _frame?.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    // The phone stops drawing when its screen turns off. A ride being recorded
    // may already hold the screen on, and must keep it afterwards.
    var release = false;
    try {
      release = !await WakelockPlus.enabled;
      if (release) await WakelockPlus.enable();
    } catch (_) {
      // Not worth failing the video over.
    }
    try {
      final report = await ReplayVideo.render(
        ride: widget.ride,
        unit: widget.unit,
        urlTemplate: basemapUrl(true),
        options: widget.options,
        areas: widget.areas,
        onProgress: (p) {
          if (!mounted) return;
          if (p > ReplayVideo.mapShare) _clock.start();
          setState(() => _progress = p);
        },
        onFrame: (image) {
          if (!mounted) return;
          final old = _frame;
          setState(() => _frame = image.clone());
          old?.dispose();
        },
        cancelled: () => _closed,
      );
      debugPrint('REPLAY $report');
      if (!mounted) return;
      setState(() {
        _path = report?.path;
        _step = report == null ? _Step.failed : _Step.done;
        _message = report == null
            ? 'There is too little track to replay.'
            : 'Your video is ready.';
      });
    } catch (e, s) {
      debugPrint('REPLAY FAILED $e\n$s');
      if (!mounted) return;
      setState(() {
        _step = _Step.failed;
        _message = 'The video could not be made. Please try again.';
      });
    } finally {
      if (release) WakelockPlus.disable().catchError((_) {});
    }
    if (!mounted || _step != _Step.done) return;
    switch (widget.then) {
      case ReplayDestination.instagram:
        await _instagram();
      case ReplayDestination.gallery:
        await _save();
      case ReplayDestination.more:
        await _share();
    }
  }

  Future<void> _run(Future<void> Function() action, String onError,
      {String? onDone}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && onDone != null) setState(() => _message = onDone);
    } catch (e) {
      debugPrint('REPLAY $onError $e');
      if (mounted) setState(() => _message = onError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _instagram() => _run(
        () => RideShare.shareVideoToInstagram(_path!,
            cardPath: widget.cardPath),
        'Could not open Instagram.',
      );

  Future<void> _share() => _run(
        () => ShareChannel.channel.invokeMethod<void>('shareFile', {
          'filePath': _path,
          'mimeType': 'video/mp4',
          'title': 'ThrottlePath replay',
        }),
        'Could not open the share menu.',
      );

  Future<void> _save() => _run(
        () async {
          await ShareChannel.saveToGallery(_path!, mimeType: 'video/mp4');
          _saved = true;
        },
        'Could not save the video.',
        onDone: 'Saved to your gallery.',
      );

  /// The time left is judged by the drawing alone; the map download before it
  /// runs at a different pace.
  String get _status {
    if (_progress <= ReplayVideo.mapShare) return 'Loading the map';
    final percent = 'Making the video, ${(_progress * 100).floor()}%';
    final drawn =
        (_progress - ReplayVideo.mapShare) / (1 - ReplayVideo.mapShare);
    if (drawn < 0.05) return percent;
    final left = _clock.elapsed.inSeconds * (1 - drawn) / drawn;
    return '$percent\n${_duration(left)} left';
  }

  static String _duration(double seconds) => seconds < 55
      ? 'About ${(seconds / 5).ceil() * 5} seconds'
      : 'About ${(seconds / 60).ceil()} min';

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    final previewHeight =
        (MediaQuery.sizeOf(context).height * 0.48).clamp(160.0, 440.0);
    return PopScope(
      // Back would silently throw away minutes of work; Cancel says so.
      canPop: _step != _Step.making,
      child: AlertDialog(
        title: const Text('Replay video'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_step != _Step.failed)
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    height: previewHeight,
                    width: previewHeight *
                        ReplayTimeline.width /
                        ReplayTimeline.height,
                    child: ColoredBox(
                      color: Colors.black,
                      child: frame == null
                          ? null
                          : RawImage(image: frame, fit: BoxFit.cover),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            if (_step == _Step.making) ...[
              LinearProgressIndicator(
                value: _progress,
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.2),
              ),
              const SizedBox(height: 12),
              // Two lines always, so the preview does not jump.
              Text('$_status${_status.contains('\n') ? '' : '\n'}',
                  textAlign: TextAlign.center),
            ] else
              Text(_message, textAlign: TextAlign.center),
          ],
        ),
        actions: [
          if (_step == _Step.done) ...[
            TextButton(
                onPressed: _busy ? null : _share, child: const Text('Share')),
            TextButton(
                onPressed: _busy || _saved ? null : _save,
                child: Text(_saved ? 'Saved' : 'Save')),
          ],
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_step == _Step.making ? 'Cancel' : 'Close'),
          ),
        ],
      ),
    );
  }
}
