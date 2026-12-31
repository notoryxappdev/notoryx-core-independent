import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/wardrive.dart';
import '../l10n/l10n.dart';

/// The colour for background noise of [dbm]: quiet, some, or a lot.
Color noiseColor(num dbm) => dbm < -100
    ? const Color(0xFF009E73)
    : dbm < -90
    ? const Color(0xFFE69F00)
    : const Color(0xFFD32F2F);

/// The noise during a drive as a line, with a mark for each ping. Tapping
/// near a mark tells about it.
class WardriveNoiseCard extends StatefulWidget {
  const WardriveNoiseCard({
    required this.noise,
    required this.records,
    super.key,
  });

  /// Oldest first.
  final List<NoiseReading> noise;
  final List<WardriveRecord> records;

  @override
  State<WardriveNoiseCard> createState() => _WardriveNoiseCardState();
}

class _WardriveNoiseCardState extends State<WardriveNoiseCard> {
  WardriveRecord? _picked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final noise = widget.noise;
    if (noise.length < 2) {
      return ListTile(
        leading: const Icon(Icons.graphic_eq),
        title: Text(l10n.noiseFloor),
        subtitle: Text(l10n.wdNoiseTooFew),
      );
    }
    final values = [for (final n in noise) n.dbm];
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final average = (values.reduce((a, b) => a + b) / values.length).round();
    final start = noise.first.at;
    final span = math.max(1, noise.last.at - start);
    final pings = [
      for (final r in widget.records)
        if (r.kind.sent && r.at >= start && r.at <= start + span) r,
    ];
    final picked = _picked;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.noiseFloor, style: theme.textTheme.titleSmall),
            Text(
              l10n.wdNoiseSummary(low, high, average),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, box) => Semantics(
                label: l10n.wdNoiseSemantics(low, high, average, pings.length),
                child: GestureDetector(
                  onTapDown: pings.isEmpty
                      ? null
                      : (tap) {
                          final at =
                              start +
                              tap.localPosition.dx / box.maxWidth * span;
                          setState(
                            () => _picked = pings.reduce(
                              (a, b) =>
                                  (a.at - at).abs() <= (b.at - at).abs()
                                  ? a
                                  : b,
                            ),
                          );
                        },
                  child: CustomPaint(
                    size: Size(box.maxWidth, 120),
                    painter: _NoisePainter(
                      noise: noise,
                      pings: pings,
                      picked: picked,
                      low: low,
                      high: high,
                      grid: theme.colorScheme.outlineVariant,
                      mark: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              picked == null
                  ? l10n.wdNoiseLegend
                  : [
                      TimeOfDay.fromDateTime(
                        DateTime.fromMillisecondsSinceEpoch(picked.at),
                      ).format(context),
                      picked.replies.isEmpty
                          ? l10n.wardriveNoRepeater
                          : l10n.wardriveRepeatersAnswered(
                              picked.replies.length,
                            ),
                      if (picked.noise case final dbm?) l10n.dbm2(dbm),
                    ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _NoisePainter extends CustomPainter {
  _NoisePainter({
    required this.noise,
    required this.pings,
    required this.picked,
    required this.low,
    required this.high,
    required this.grid,
    required this.mark,
  });

  final List<NoiseReading> noise;
  final List<WardriveRecord> pings;
  final WardriveRecord? picked;
  final int low;
  final int high;
  final Color grid;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    final start = noise.first.at;
    final span = math.max(1, noise.last.at - start);
    // At least 10 dB high, so a steady reading looks steady.
    final room = math.max(10, high - low);
    final bottom = (low + high - room) / 2;
    const marks = 14.0;
    final height = size.height - marks - 4;
    double x(int at) => (at - start) / span * size.width;
    double y(num dbm) => 2 + height - (dbm - bottom) / room * height;

    canvas.drawLine(
      Offset(0, height + 2),
      Offset(size.width, height + 2),
      Paint()..color = grid,
    );
    for (var i = 1; i < noise.length; i++) {
      final (a, b) = (noise[i - 1], noise[i]);
      canvas.drawLine(
        Offset(x(a.at), y(a.dbm)),
        Offset(x(b.at), y(b.dbm)),
        Paint()
          ..color = noiseColor(math.max(a.dbm, b.dbm))
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
    }
    for (final p in pings) {
      final at = Offset(x(p.at).clamp(5, size.width - 5), size.height - 6);
      final heard = p.replies.isNotEmpty;
      final paint = Paint()
        ..color = heard ? const Color(0xFF009E73) : const Color(0xFFD32F2F)
        ..strokeWidth = 2;
      // A dot or a cross, so the colour isn't all there is to go by.
      if (heard) {
        canvas.drawCircle(at, 4, paint);
      } else {
        canvas
          ..drawLine(at.translate(-3, -3), at.translate(3, 3), paint)
          ..drawLine(at.translate(-3, 3), at.translate(3, -3), paint);
      }
      if (identical(p, picked)) {
        canvas.drawLine(
          Offset(at.dx, 0),
          Offset(at.dx, height + 2),
          Paint()
            ..color = mark
            ..strokeWidth = 1,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_NoisePainter old) =>
      old.noise != noise ||
      old.pings.length != pings.length ||
      old.picked != picked ||
      old.grid != grid ||
      old.mark != mark;
}
