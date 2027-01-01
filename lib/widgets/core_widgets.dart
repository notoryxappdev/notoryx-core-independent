/// The small pieces the main screens are built from: tiles, rows, labels
/// and readings, all drawn from the theme's [CorePalette].
library;

import 'package:flutter/material.dart';

import '../app/signal_scale.dart';
import '../theme/core_palette.dart';
import 'backdrop.dart';
import 'light_tap.dart';

/// A rounded, see-through surface that can be tapped.
class CoreTile extends StatelessWidget {
  const CoreTile({
    super.key,
    required this.child,
    this.onTap,
    this.radius = 20,
    this.strength = 0.05,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;

  /// How bright the glass is on a dark theme.
  final double strength;

  @override
  Widget build(BuildContext context) => Material(
    color: BackdropGround.fill(
      context,
      CorePalette.of(context).glass(strength),
    ),
    borderRadius: BorderRadius.circular(radius),
    clipBehavior: Clip.antiAlias,
    child: switch (onTap) {
      null => child,
      final tap => InkWell(
        onTap: () {
          lightTap();
          tap();
        },
        child: child,
      ),
    },
  );
}

/// A quiet heading over a group.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.lg, Gap.lg, Gap.sm),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: TextStyle(
                color: CorePalette.of(context).muted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// One line on its own tile: an icon, a title with a note under it, and
/// something at the end, a chevron when it opens a page.
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.title,
    this.note,
    this.icon,
    this.trailing,
    this.onTap,
    this.titleColour,
    this.margin = const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
  });

  final String title;
  final String? note;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? titleColour;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    return Padding(
      padding: margin,
      child: MergeSemantics(
        child: CoreTile(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Gap.lg,
              vertical: Gap.md,
            ),
            child: Row(
              children: [
                if (icon case final icon?) ...[
                  Icon(icon, size: 20, color: p.muted),
                  const SizedBox(width: Gap.md),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: titleColour ?? p.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (note case final note?)
                        Text(
                          note,
                          style: TextStyle(color: p.muted, fontSize: 13),
                        ),
                    ],
                  ),
                ),
                if (trailing ?? _chevron(p) case final end?) ...[
                  const SizedBox(width: Gap.sm),
                  end,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget? _chevron(CorePalette p) => onTap == null
      ? null
      : Icon(Icons.chevron_right_rounded, size: 20, color: p.faint);
}

/// A square-ish tile with an icon beside its name, for a grid of tools.
class ToolCard extends StatelessWidget {
  const ToolCard({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    return CoreTile(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: p.ink, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: p.ink,
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lays [children] out in rows of [columns], each row as tall as its
/// tallest tile, so large text makes a tile grow instead of cutting it off.
class TileGrid extends StatelessWidget {
  const TileGrid({
    super.key,
    required this.children,
    this.columns = 2,
    this.gap = 10,
  });

  final List<Widget> children;
  final int columns;
  final double gap;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var start = 0; start < children.length; start += columns)
        Padding(
          padding: EdgeInsets.only(top: start == 0 ? 0 : gap),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: gap,
              children: [
                for (var i = start; i < start + columns; i++)
                  Expanded(
                    child: i < children.length
                        ? children[i]
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
        ),
    ],
  );
}

/// A signal-to-noise ratio as four bars and its value, so the rating never
/// rests on colour alone.
class SnrReading extends StatelessWidget {
  const SnrReading(this.db, {super.key});

  final double db;

  static int barsFor(double db) => switch (SignalGrade.of(db)) {
    SignalGrade.good => db >= 5 ? 4 : 3,
    SignalGrade.fair => 2,
    SignalGrade.poor => 1,
  };

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final lit = barsFor(db);
    return Semantics(
      label: 'SNR ${db.toStringAsFixed(1)} dB',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 2,
        children: [
          for (var bar = 1; bar <= 4; bar++)
            DecoratedBox(
              decoration: BoxDecoration(
                color: bar <= lit ? p.snr(db) : p.line,
                borderRadius: BorderRadius.circular(1),
              ),
              child: SizedBox(width: 4, height: 3.0 + bar * 3),
            ),
          const SizedBox(width: Gap.xs),
          Text(db.toStringAsFixed(1), style: CorePalette.mono(color: p.ink)),
        ],
      ),
    );
  }
}

/// A status dot. It gives one soft ripple each time [beat] changes, so a
/// moving dot means the radio really heard something just now.
class BeatDot extends StatefulWidget {
  const BeatDot({super.key, required this.colour, this.beat, this.size = 10});

  final Color colour;
  final Object? beat;
  final double size;

  @override
  State<BeatDot> createState() => _BeatDotState();
}

class _BeatDotState extends State<BeatDot> with SingleTickerProviderStateMixin {
  late final AnimationController _ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didUpdateWidget(BeatDot old) {
    super.didUpdateWidget(old);
    if (widget.beat != old.beat && !MediaQuery.disableAnimationsOf(context)) {
      _ripple.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ripple.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size,
    child: AnimatedBuilder(
      animation: _ripple,
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: widget.colour,
          shape: BoxShape.circle,
          boxShadow: _ripple.isAnimating
              ? [
                  BoxShadow(
                    color: widget.colour.withValues(
                      alpha: 0.5 * (1 - _ripple.value),
                    ),
                    spreadRadius: widget.size * _ripple.value,
                  ),
                ]
              : null,
        ),
      ),
    ),
  );
}

/// The NOTORYX mark as a rounded tile. It always sits by the name, so
/// screen readers skip it.
class NotoryxMark extends StatelessWidget {
  const NotoryxMark({super.key, this.size = 26});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: Image.asset(
        'assets/images/notoryx_logo.png',
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
      ),
    ),
  );
}
