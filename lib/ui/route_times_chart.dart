import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../core/date_format.dart';
import '../core/duration_format.dart';
import '../data/models/ride.dart';
import '../theme/app_theme.dart';
import 'chart_frame.dart';
import 'chart_math.dart';

/// Moving time of each run of a route, in the order they were ridden, against the
/// usual time as a dashed line.
///
/// Runs are evenly spaced, not placed by date: a fortnight off the bike would
/// otherwise squeeze the runs around it into a smear.
class RouteTimesChart extends StatelessWidget {
  const RouteTimesChart({
    super.key,
    required this.rides,
    required this.usualSeconds,
  });

  /// Oldest first.
  final List<Ride> rides;
  final int usualSeconds;

  @override
  Widget build(BuildContext context) {
    final cx = AppColors.of(context);
    final minutes = [for (final r in rides) r.movingSeconds / 60];
    final low = minutes.reduce(math.min), high = minutes.reduce(math.max);
    // Whole minutes at least, so no two ticks can round to the same label.
    final step = math.max(1.0, niceInterval(high - low, 3));
    final minY = math.max(0.0, ((low / step).floor() - 1) * step);
    final maxY = ((high / step).ceil() + 1) * step;
    final tick = TextStyle(
        color: cx.textTertiary, fontSize: 12, fontFeatures: kTabularFigures);

    String day(Ride r) {
      final d = r.startTime.toLocal();
      return '${shortMonth(d.month)} ${d.day}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AxisCaption('MINUTES'),
        const SizedBox(height: 8),
        SizedBox(
          height: 180,
          child: LineChart(
            duration: Duration.zero,
            LineChartData(
              minY: minY,
              maxY: maxY,
              minX: 0,
              maxX: math.max(1, rides.length - 1).toDouble(),
              borderData: FlBorderData(show: false),
              gridData: FlGridData(
                drawVerticalLine: false,
                horizontalInterval: step,
                getDrawingHorizontalLine: (_) => FlLine(
                    color: cx.border, strokeWidth: 1, dashArray: const [4, 4]),
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                bottomTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 34,
                    interval: step,
                    getTitlesWidget: (v, _) =>
                        Text(v.toStringAsFixed(0), style: tick),
                  ),
                ),
              ),
              extraLinesData: ExtraLinesData(horizontalLines: [
                HorizontalLine(
                  y: usualSeconds / 60,
                  color: cx.textDim,
                  strokeWidth: 1.5,
                  dashArray: const [6, 5],
                  label: HorizontalLineLabel(
                    show: true,
                    alignment: Alignment.topRight,
                    style: TextStyle(color: cx.textDim, fontSize: 12),
                    labelResolver: (_) => 'usual',
                  ),
                ),
              ]),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => cx.surface,
                  tooltipBorder: BorderSide(color: cx.accentInk),
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipItems: (touched) => [
                    for (final s in touched)
                      LineTooltipItem(
                        '${day(rides[s.spotIndex])}\n',
                        TextStyle(color: cx.textDim, fontSize: 12),
                        children: [
                          TextSpan(
                            text: formatDuration(
                                rides[s.spotIndex].movingSeconds),
                            style: TextStyle(
                              color: cx.textBright,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: [
                    for (var i = 0; i < minutes.length; i++)
                      FlSpot(i.toDouble(), minutes[i]),
                  ],
                  color: cx.accentInk,
                  barWidth: 1.5,
                  dotData: FlDotData(
                    // Past this many the dots touch and hide the line.
                    show: rides.length <= 40,
                    getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                        radius: 2.5, color: cx.accentInk, strokeWidth: 0),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(left: 34),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(day(rides.first), style: tick),
              if (rides.length > 1) Text(day(rides.last), style: tick),
            ],
          ),
        ),
      ],
    );
  }
}
