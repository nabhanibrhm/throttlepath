import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../core/maps_directions.dart';
import '../services/share_channel.dart';
import '../theme/app_theme.dart';

/// Asks how to use [path] in Google Maps, then opens it there.
///
/// [live] is a ride still being recorded: riding it again makes no sense yet, and
/// a ride back near its start may still be going somewhere, so the way back is
/// always offered.
Future<void> showMapsDirections(
  BuildContext context, {
  required List<LatLng> path,
  bool live = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final cx = AppColors.of(context);
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      backgroundColor: cx.surfaceRaised,
      content: Text(text, style: TextStyle(color: cx.textBright)),
    ));

  if (path.length < 2) {
    say('There is no route to open yet.');
    return;
  }
  final url = await showModalBottomSheet<Uri>(
    context: context,
    backgroundColor: cx.surfaceRaised,
    isScrollControlled: true,
    builder: (_) => _DirectionsSheet(path: path, live: live),
  );
  if (url == null) return;
  try {
    await ShareChannel.channel.invokeMethod('openMaps', {'url': '$url'});
  } catch (_) {
    say('Could not open Google Maps.');
  }
}

class _DirectionsSheet extends StatelessWidget {
  const _DirectionsSheet({required this.path, required this.live});

  final List<LatLng> path;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final cx = AppColors.of(context);
    Widget option(IconData icon, String title, String detail, Uri Function() url) =>
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
          leading: Icon(icon, color: cx.accentInk),
          title: Text(title,
              style: TextStyle(
                  color: cx.textBright, fontWeight: FontWeight.w700)),
          subtitle: Text(detail, style: TextStyle(color: cx.textDim)),
          onTap: () => Navigator.of(context).pop(url()),
        );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 20, bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Open in Google Maps',
                  style: TextStyle(
                      color: cx.textBright,
                      fontSize: 18,
                      fontWeight: FontWeight.w700)),
            ),
            if (live || !isRoundTrip(path))
              option(Icons.u_turn_left, 'Way back, same roads',
                  'To the start, along the way you came', () => wayBackSameRoads(path)),
            option(Icons.bolt, 'Fastest way to the start',
                'Google picks the road', () => wayBackFastest(path)),
            if (!live)
              option(Icons.replay, 'Ride it again',
                  'From the start to the end', () => rideAgain(path)),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                'Starts from where you are now. Google picks the road between '
                'stops, so parts can differ from your ride.',
                style: TextStyle(color: cx.textDim, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
