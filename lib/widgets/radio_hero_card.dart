import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import 'backdrop.dart';
import 'core_widgets.dart';

/// The first thing on Home: which radio this is, whether it's live, and
/// its battery and signal as two rings with the figures beside them.
class RadioHeroCard extends StatelessWidget {
  const RadioHeroCard({
    super.key,
    required this.name,
    required this.status,
    required this.online,
    required this.nodes,
    this.quiet = false,
    this.volts,
    this.percent,
    this.snr,
    this.rssi,
    this.beat,
    this.onTap,
  });

  final String name;

  /// The word by the dot, such as "Live · BLE".
  final String status;
  final bool online;

  /// Connected, but nothing has come from the radio for a while. The card
  /// turns amber then, as live would be wrong.
  final bool quiet;
  final int nodes;
  final double? volts;
  final int? percent;
  final double? snr;
  final int? rssi;

  /// Changes each time the radio hears something, to pulse the dot.
  final Object? beat;
  final VoidCallback? onTap;

  static const _none = '\u2014';

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final l10n = context.l10n;
    final quiet = online && this.quiet;
    final statusColour = quiet
        ? p.warn
        : online
        ? p.signal
        : p.muted;
    final signalColour = switch (snr) {
      null => p.faint,
      final db => p.snr(db),
    };
    final figures = [
      (
        l10n.infoBattery,
        volts == null ? _none : '${volts!.toStringAsFixed(2)} V',
        p.battery(percent),
      ),
      ('SNR', snr == null ? _none : snr!.toStringAsFixed(1), signalColour),
      ('RSSI', rssi == null ? _none : '$rssi', p.second),
      (l10n.navNodes, '$nodes', p.accent),
    ];
    return Material(
      color: BackdropGround.fill(context, Colors.transparent),
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              quiet
                  ? p.warn.withValues(alpha: 0.34)
                  : p.accent.withValues(alpha: 0.17),
              Colors.white.withValues(alpha: p.dark ? 0.04 : 0.7),
              p.raised,
            ],
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: Gap.sm,
                  children: [
                    BeatDot(colour: statusColour, beat: beat),
                    Expanded(
                      child: Text(
                        status.toUpperCase(),
                        style: CorePalette.mono(
                          size: 11.5,
                          weight: FontWeight.w700,
                          color: statusColour,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 32,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.1,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  spacing: 18,
                  children: [
                    // The figures beside it say the same in words.
                    ExcludeSemantics(
                      child: SizedBox.square(
                        dimension: 132,
                        child: CustomPaint(
                          painter: _Rings(
                            outer: _snrShare(snr),
                            outerColour: signalColour,
                            inner: (percent ?? 0) / 100,
                            innerColour: p.battery(percent),
                            track: p.faint.withValues(alpha: 0.35),
                          ),
                          child: Center(
                            child: SizedBox(
                              width: 72,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  percent == null ? _none : '$percent%',
                                  style: CorePalette.mono(
                                    size: 22,
                                    weight: FontWeight.w800,
                                    color: p.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        spacing: 10,
                        children: [
                          for (final (label, value, colour) in figures)
                            _Figure(label: label, value: value, dot: colour),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Where [db] falls between barely heard (−20) and as good as it gets
  /// (10), 0 to 1.
  static double _snrShare(double? db) =>
      db == null ? 0 : ((db + 20) / 30).clamp(0.04, 1.0);
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, required this.dot});

  final String label;
  final String value;
  final Color dot;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    return MergeSemantics(
      child: Row(
        spacing: Gap.sm,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            child: const SizedBox.square(dimension: 8),
          ),
          Expanded(
            child: Text(label, style: TextStyle(color: p.muted, fontSize: 13)),
          ),
          Text(
            value,
            style: CorePalette.mono(
              size: 16,
              weight: FontWeight.w700,
              color: p.ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// Two rings filling clockwise from the top.
class _Rings extends CustomPainter {
  const _Rings({
    required this.outer,
    required this.outerColour,
    required this.inner,
    required this.innerColour,
    required this.track,
  });

  final double outer, inner;
  final Color outerColour, innerColour, track;

  static const _width = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2 - _width;
    _ring(canvas, size, radius, outer, outerColour);
    _ring(canvas, size, radius - 14, inner, innerColour);
  }

  void _ring(Canvas canvas, Size size, double radius, double share, Color c) {
    final area = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: radius,
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _width
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(area, pen..color = track);
    if (share <= 0) return;
    canvas.drawArc(
      area,
      -math.pi / 2,
      share.clamp(0, 1) * 2 * math.pi,
      false,
      pen..color = c,
    );
  }

  @override
  bool shouldRepaint(_Rings old) =>
      old.outer != outer ||
      old.inner != inner ||
      old.outerColour != outerColour ||
      old.innerColour != innerColour ||
      old.track != track;
}
