import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/telemetry.dart' show TelemetryPoint;
import '../l10n/l10n.dart';

/// How far back the charts reach.
enum TelemetryRange {
  hour(Duration(hours: 1)),
  sixHours(Duration(hours: 6)),
  day(Duration(hours: 24)),
  week(Duration(days: 7)),
  all(null);

  const TelemetryRange(this.span);

  /// The range's name in the app's language.
  String label(AppLocalizations l10n) => switch (this) {
    hour => l10n.range1h,
    sixHours => l10n.range6h,
    day => l10n.range24h,
    week => l10n.range7Days,
    all => l10n.rangeAll,
  };

  final Duration? span;
}

/// One value over time: its name, latest value, low and high, and a line
/// chart once there are two readings.
class HistoryChartCard extends StatelessWidget {
  const HistoryChartCard({
    required this.label,
    required this.points,
    required this.format,
    this.reference,
    this.minSpan = 0,
    super.key,
  });

  /// The least the chart's height stands for, so small wobbles in a steady
  /// value don't look like swings.
  final double minSpan;

  final String label;

  /// A level to mark with a line across the chart, such as the voltage
  /// under which a battery counts as low.
  final double? reference;

  /// Oldest first; at least one.
  final List<TelemetryPoint> points;

  /// A value with its unit, e.g. "-112 dBm".
  final String Function(double) format;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final values = points.map((p) => p.value);
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final last = points.last.value;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: theme.textTheme.titleSmall)),
                Text(format(last)),
              ],
            ),
            Text(
              context.l10n.readingsLowHigh(
                points.length,
                format(low),
                format(high),
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (points.length < 2)
              Text(
                context.l10n.theChartAppearsAfterASecond,
                style: theme.textTheme.bodySmall,
              )
            else
              Semantics(
                label: context.l10n.chartSemantics(
                  label,
                  points.length,
                  format(points.first.value),
                  format(last),
                ),
                child: ExcludeSemantics(
                  child: SizedBox(
                    height: 96,
                    child: CustomPaint(
                      painter: _LinePainter(
                        points: points,
                        reference: reference,
                        minSpan: minSpan,
                        line: theme.colorScheme.primary,
                        grid: theme.colorScheme.outlineVariant,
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
}

/// A plain line through the points, spaced by time, with the low and high
/// marked by faint lines top and bottom.
class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.points,
    required this.line,
    required this.grid,
    this.reference,
    this.minSpan = 0,
  });

  final List<TelemetryPoint> points;
  final double? reference;
  final double minSpan;
  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final start = points.first.at.millisecondsSinceEpoch;
    final span = math.max(1, points.last.at.millisecondsSinceEpoch - start);
    var low = points.first.value;
    var high = low;
    for (final p in points) {
      low = math.min(low, p.value);
      high = math.max(high, p.value);
    }
    if (reference case final level?) {
      low = math.min(low, level);
      high = math.max(high, level);
    }
    if (high - low < minSpan) {
      final middle = (high + low) / 2;
      low = middle - minSpan / 2;
      high = middle + minSpan / 2;
    }
    final range = high - low == 0 ? 1.0 : high - low;
    const pad = 4.0;
    final h = size.height - pad * 2;

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    canvas
      ..drawLine(const Offset(0, pad), Offset(size.width, pad), gridPaint)
      ..drawLine(
        Offset(0, size.height - pad),
        Offset(size.width, size.height - pad),
        gridPaint,
      );

    if (reference case final level?) {
      final y = pad + h - (level - low) / range * h;
      // Dashes, so it can't be taken for the readings.
      for (var x = 0.0; x < size.width; x += 10) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 5, size.width), y),
          Paint()
            ..color = line.withValues(alpha: 0.6)
            ..strokeWidth = 1.5,
        );
      }
    }

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final x = (p.at.millisecondsSinceEpoch - start) / span * size.width;
      final y = pad + h - (p.value - low) / range * h;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.points != points ||
      old.reference != reference ||
      old.minSpan != minSpan ||
      old.line != line ||
      old.grid != grid;
}
