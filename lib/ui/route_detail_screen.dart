import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/date_format.dart';
import '../core/duration_format.dart';
import '../core/units.dart';
import '../data/models/ride.dart';
import '../data/route_summary.dart';
import '../providers/history_providers.dart';
import '../providers/settings_providers.dart';
import '../theme/app_theme.dart';
import 'chart_frame.dart';
import 'hairline_row.dart';
import 'ride_detail_screen.dart';
import 'route_times_chart.dart';
import 'routes_screen.dart' show routeTitle;

/// One route: its best, usual and latest times, how they have moved, and every
/// run of it.
///
/// Takes a key, not a [RouteSummary], so a ride renamed or deleted from here is
/// reflected on the way back.
class RouteDetailScreen extends ConsumerWidget {
  const RouteDetailScreen({super.key, required this.routeKey});

  final String routeKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cx = AppColors.of(context);
    final unit = ref.watch(speedUnitProvider);
    final routes = ref.watch(routesProvider);
    final route =
        routes.valueOrNull?.where((r) => r.key == routeKey).firstOrNull;
    return Scaffold(
      backgroundColor: cx.canvas,
      appBar: AppBar(
        backgroundColor: cx.canvas,
        foregroundColor: cx.textBright,
        elevation: 0,
        title: Text(
          route?.period == null ? 'Route' : '${route!.period!.label} route',
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      body: route != null
          ? _Body(route: route, unit: unit)
          : Center(
              child: routes.isLoading
                  ? CircularProgressIndicator(color: cx.accentInk)
                  : Text(
                      'This route has fewer than $kMinRouteRuns runs now.',
                      style: TextStyle(color: cx.textDim),
                    ),
            ),
    );
  }
}

/// What the times say, in a sentence.
String routeTakeaway(RouteSummary route) {
  final trend = route.trendSeconds;
  if (trend == null) {
    final more = kTrendRuns * 2 - route.regularRides.length;
    return '$more more run${more == 1 ? '' : 's'} and this will say whether you '
        'are getting faster.';
  }
  if (trend.abs() < kTrendNoiseSeconds) {
    return 'Your last $kTrendRuns runs took about as long as the $kTrendRuns '
        'before.';
  }
  return '${trend < 0 ? '▲ ' : ''}Your last $kTrendRuns runs were '
      '${formatClock(trend.abs())} ${trend < 0 ? 'faster' : 'slower'} than the '
      '$kTrendRuns before.';
}

class _Body extends StatelessWidget {
  const _Body({required this.route, required this.unit});

  final RouteSummary route;
  final SpeedUnit unit;

  @override
  Widget build(BuildContext context) {
    final cx = AppColors.of(context);
    final t = Theme.of(context).textTheme;
    final regular = route.regularRides;
    final detours = route.runs.length - regular.length;
    final km = unit.distanceMeters(route.usualMeters).toStringAsFixed(1);

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(kRowGutter, 4, kRowGutter, 20),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  routeTitle(route),
                  style: TextStyle(
                    color: cx.textBright,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${route.runs.length} runs · about $km ${unit.distanceLabel}',
                  style: TextStyle(color: cx.textDim, fontSize: 14),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    _Time('BEST', route.bestSeconds, bold: true),
                    _Time('USUAL', route.usualSeconds),
                    _Time('LATEST', route.latest.movingSeconds),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Moving time, stops not counted.'
                  '${detours == 0 ? '' : ' $detours detour${detours == 1 ? '' : 's'}'
                      ' left out of best and usual.'}',
                  style: t.bodySmall,
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: ChartFrame(
            title: 'TIME PER RUN',
            takeaway: routeTakeaway(route),
            child: RouteTimesChart(
              // Oldest on the left, like every other time axis in the app.
              rides: regular.reversed.toList(),
              usualSeconds: route.usualSeconds,
            ),
          ),
        ),
        const SliverToBoxAdapter(
          child: SectionLabel(label: 'Runs', rule: false),
        ),
        SliverList.builder(
          itemCount: route.runs.length,
          itemBuilder: (_, i) => _RunRow(
            run: route.runs[i],
            isBest: !route.runs[i].isDetour &&
                route.runs[i].ride.movingSeconds == route.bestSeconds,
            unit: unit,
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

class _Time extends StatelessWidget {
  const _Time(this.label, this.seconds, {this.bold = false});

  final String label;
  final int seconds;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final cx = AppColors.of(context);
    final t = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.labelSmall),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              formatDuration(seconds),
              style: t.headlineSmall!.copyWith(
                color: cx.textBright,
                fontWeight: bold ? FontWeight.w800 : null,
                fontFeatures: kTabularFigures,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RunRow extends StatelessWidget {
  const _RunRow({required this.run, required this.isBest, required this.unit});

  final RouteRun run;
  final bool isBest;
  final SpeedUnit unit;

  @override
  Widget build(BuildContext context) {
    final cx = AppColors.of(context);
    final t = Theme.of(context).textTheme;
    final Ride ride = run.ride;
    final note = isBest
        ? 'best'
        : run.isDetour
            ? 'detour'
            : null;
    return HairlineRow(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => RideDetailScreen(ride: ride),
      )),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  runDate(ride.startTime),
                  style: TextStyle(
                    color: cx.textBright,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${unit.distanceMeters(ride.totalDistanceMeters).toStringAsFixed(1)} '
                  '${unit.distanceLabel} · '
                  '${unit.speed(ride.averageSpeedKmh).toStringAsFixed(0)} avg',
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
                formatDuration(ride.movingSeconds),
                style: TextStyle(
                  color: run.isDetour ? cx.textDim : cx.textBright,
                  fontSize: 16,
                  fontWeight: isBest ? FontWeight.w800 : FontWeight.w600,
                  fontFeatures: kTabularFigures,
                ),
              ),
              if (note != null) Text(note, style: t.bodySmall),
            ],
          ),
          const SizedBox(width: 6),
          Icon(Icons.chevron_right, color: cx.textDim, size: 20),
        ],
      ),
    );
  }
}

/// "Dec 22 · 05:23", with the year once it is not this one.
String runDate(DateTime when, {DateTime? now}) {
  final d = when.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final year = d.year == (now ?? DateTime.now()).year ? '' : ', ${d.year}';
  return '${shortMonth(d.month)} ${d.day}$year · ${two(d.hour)}:${two(d.minute)}';
}
