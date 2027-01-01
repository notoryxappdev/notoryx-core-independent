import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';

/// The large card the connection page opens with: what is going on with the
/// search, in plain words, and one button.
class SearchCard extends StatelessWidget {
  const SearchCard({
    required this.title,
    required this.active,
    this.note,
    this.icon = Icons.bluetooth_searching,
    this.button,
    super.key,
  });

  final String title;
  final String? note;
  final IconData icon;

  /// Whether something is going on, which the ripples show.
  final bool active;
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.sm),
      child: CoreTile(
        radius: 28,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              children: [
                ExcludeSemantics(
                  child: _Radar(icon: icon, active: active),
                ),
                const SizedBox(height: Gap.md),
                Semantics(
                  liveRegion: true,
                  container: true,
                  child: Column(
                    children: [
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: text.titleLarge?.copyWith(color: p.ink),
                      ),
                      if (note case final note?) ...[
                        const SizedBox(height: Gap.xs),
                        Text(
                          note,
                          textAlign: TextAlign.center,
                          style: text.bodyMedium?.copyWith(color: p.muted),
                        ),
                      ],
                    ],
                  ),
                ),
                if (button case final button?) ...[
                  const SizedBox(height: Gap.lg),
                  button,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rings around a picture, spreading outward while [active]. They stand
/// still for anyone who asked their phone for less motion.
class _Radar extends StatefulWidget {
  const _Radar({required this.icon, required this.active});

  final IconData icon;
  final bool active;

  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final _spread = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  void _run() {
    final moving = widget.active && !MediaQuery.disableAnimationsOf(context);
    if (moving == _spread.isAnimating) return;
    moving ? _spread.repeat() : _spread.reset();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(_Radar old) {
    super.didUpdateWidget(old);
    _run();
  }

  @override
  void dispose() {
    _spread.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: 132,
        child: CustomPaint(
          key: const ValueKey('connect-radar'),
          painter: RadarPainter(
            spread: _spread,
            colour: widget.active ? p.accent : p.muted,
          ),
          child: Center(child: Icon(widget.icon, size: 36, color: p.ink)),
        ),
      ),
    );
  }
}

/// Paints the rings of the search card.
class RadarPainter extends CustomPainter {
  RadarPainter({required this.spread, required this.colour})
    : super(repaint: spread);

  final Animation<double> spread;
  final Color colour;

  static const _rings = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final full = size.shortestSide / 2;
    canvas.drawCircle(
      centre,
      full * 0.44,
      Paint()..color = colour.withValues(alpha: 0.16),
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (var i = 0; i < _rings; i++) {
      final at = (spread.value + i / _rings) % 1;
      canvas.drawCircle(
        centre,
        full * (0.44 + 0.55 * at),
        pen..color = colour.withValues(alpha: 0.5 * (1 - at)),
      );
    }
  }

  @override
  bool shouldRepaint(RadarPainter old) =>
      old.colour != colour || old.spread != spread;
}

/// How well a radio nearby comes in over Bluetooth.
enum NearbySignal {
  strong(4),
  usable(2),
  weak(1);

  const NearbySignal(this.bars);

  final int bars;

  factory NearbySignal.of(int dBm) => switch (dBm) {
    >= -70 => strong,
    >= -85 => usable,
    _ => weak,
  };

  String label(AppLocalizations l10n) => switch (this) {
    strong => l10n.signalStrong,
    usable => l10n.signalUsable,
    weak => l10n.signalWeak,
  };
}

/// The signal of a radio nearby as four bars.
class NearbySignalBars extends StatelessWidget {
  const NearbySignalBars(this.signal, {super.key});

  final NearbySignal signal;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final colour = switch (signal) {
      NearbySignal.strong => p.signal,
      NearbySignal.usable => p.warn,
      NearbySignal.weak => p.alert,
    };
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 3,
        children: [
          for (var bar = 1; bar <= 4; bar++)
            DecoratedBox(
              decoration: BoxDecoration(
                color: bar <= signal.bars ? colour : p.lineStrong,
                borderRadius: BorderRadius.circular(1.5),
              ),
              child: SizedBox(width: 5, height: 2.0 + bar * 4),
            ),
        ],
      ),
    );
  }
}

/// Another way to a radio, as a tile. [open] is null for a tile that does
/// something at once instead of unfolding.
typedef WayTile = ({
  String id,
  IconData icon,
  String label,
  bool? open,
  VoidCallback? onTap,
});

/// The other ways to a radio side by side, or under each other where the
/// words would not fit.
class WayTiles extends StatelessWidget {
  const WayTiles(this.ways, {super.key});

  final List<WayTile> ways;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
    child: LayoutBuilder(
      builder: (context, room) {
        final wide = MediaQuery.textScalerOf(context).scale(96);
        final fits = math.max(1, room.maxWidth ~/ wide);
        return TileGrid(
          columns: math.min(ways.length, fits),
          children: [for (final way in ways) _Way(way)],
        );
      },
    ),
  );
}

class _Way extends StatelessWidget {
  const _Way(this.way);

  final WayTile way;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final colour = way.onTap == null ? p.faint : p.ink;
    return Semantics(
      button: true,
      enabled: way.onTap != null,
      expanded: way.open,
      child: CoreTile(
        key: ValueKey('connect-way-${way.id}'),
        radius: 22,
        strength: way.open ?? false ? 0.16 : 0.08,
        onTap: way.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: Gap.sm,
            children: [
              Icon(way.icon, color: colour, size: 26),
              Text(
                way.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colour,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
              if (way.open case final open?)
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  color: p.muted,
                  size: 18,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
