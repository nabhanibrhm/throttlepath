import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/duration_format.dart';
import '../core/units.dart';
import '../data/route_summary.dart';
import '../providers/history_providers.dart';
import '../providers/settings_providers.dart';
import '../theme/app_theme.dart';
import 'hairline_row.dart';
import 'place_route_label.dart';
import 'route_detail_screen.dart';

/// The routes the rider keeps coming back to, most ridden first.
class RoutesScreen extends ConsumerWidget {
  const RoutesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cx = AppColors.of(context);
    final unit = ref.watch(speedUnitProvider);
    return Scaffold(
      backgroundColor: cx.canvas,
      appBar: AppBar(
        backgroundColor: cx.canvas,
        foregroundColor: cx.textBright,
        elevation: 0,
        title:
            Text('My routes', style: Theme.of(context).textTheme.titleLarge),
      ),
      body: ref.watch(routesProvider).when(
            loading: () =>
                Center(child: CircularProgressIndicator(color: cx.accentInk)),
            error: (e, _) => _Message('Could not load your routes:\n$e'),
            data: (routes) => routes.isEmpty
                ? const _Message('No routes yet. Ride the same way '
                    '$kMinRouteRuns times and it shows up here.')
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: routes.length,
                    itemBuilder: (_, i) =>
                        _RouteRow(route: routes[i], unit: unit),
                  ),
          ),
    );
  }
}

/// The words for a route's two ends, whatever is known of them.
String routeTitle(RouteSummary route) =>
    PlaceRouteLabel.label(route.startPlace, route.endPlace) ?? 'Unnamed route';

class _RouteRow extends StatelessWidget {
  const _RouteRow({required this.route, required this.unit});

  final RouteSummary route;
  final SpeedUnit unit;

  @override
  Widget build(BuildContext context) {
    final cx = AppColors.of(context);
    final t = Theme.of(context).textTheme;
    final km = unit.distanceMeters(route.usualMeters).toStringAsFixed(1);
    return HairlineRow(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => RouteDetailScreen(routeKey: route.key),
      )),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (route.period case final period?)
                  Text(period.label.toUpperCase(), style: t.labelSmall),
                const SizedBox(height: 3),
                Text(
                  routeTitle(route),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cx.textBright,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${route.runs.length} runs · $km ${unit.distanceLabel} · '
                  'best ${formatDuration(route.bestSeconds)}',
                  style: t.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatDuration(route.usualSeconds),
                style: TextStyle(
                  color: cx.textBright,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  fontFeatures: kTabularFigures,
                ),
              ),
              Text('usual', style: t.bodySmall),
            ],
          ),
          const SizedBox(width: 6),
          Icon(Icons.chevron_right, color: cx.textDim, size: 20),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.of(context).textDim, fontSize: 15),
          ),
        ),
      );
}
