import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/core_palette.dart';

/// Which main tab the ground sits behind. Each places its glows a little
/// differently, so changing tabs doesn't look like the same page again.
enum BackdropScene { home, chats, nodes, map, more }

/// The theme's own ground: black leather on BLACKOUT, and on the others
/// the page colour with two soft glows that drift slowly.
class ThemeBackdrop extends StatefulWidget {
  const ThemeBackdrop({
    super.key,
    this.scene = BackdropScene.home,
    this.still = false,
  });

  final BackdropScene scene;

  /// Keeps the glows where they are, to save power.
  final bool still;

  @override
  State<ThemeBackdrop> createState() => _ThemeBackdropState();
}

class _ThemeBackdropState extends State<ThemeBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 14),
  );

  void _run() {
    final still =
        widget.still ||
        CorePalette.of(context).leather ||
        MediaQuery.disableAnimationsOf(context);
    if (still) {
      _drift.value = 0;
    } else if (!_drift.isAnimating) {
      _drift.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(ThemeBackdrop old) {
    super.didUpdateWidget(old);
    _run();
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CorePalette.of(context);
    if (palette.leather) return const _Leather();
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: GlowPainter(
          scene: widget.scene,
          palette: palette,
          drift: _drift,
        ),
      ),
    );
  }
}

/// Black pebbled leather: a seamless tile, darker toward the bottom.
class _Leather extends StatelessWidget {
  const _Leather();

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: CorePalette.of(context).page,
        image: const DecorationImage(
          image: AssetImage('assets/images/leather.png'),
          repeat: ImageRepeat.repeat,
          alignment: Alignment.topLeft,
          scale: 2.5,
          filterQuality: FilterQuality.medium,
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.15),
              Colors.black.withValues(alpha: 0.30),
            ],
          ),
        ),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

/// One glow: its centre as a share of the page, its radius as a share of
/// the page's shorter side, and how strong it is.
typedef _Glow = ({double x, double y, double radius, double strength});

/// Paints the two glows of a [ThemeBackdrop].
class GlowPainter extends CustomPainter {
  GlowPainter({required this.scene, required this.palette, required this.drift})
    : super(repaint: drift);

  final BackdropScene scene;
  final CorePalette palette;
  final Animation<double> drift;

  (_Glow, _Glow) get _glows => switch (scene) {
    BackdropScene.home => (
      (x: 0.23, y: 0.08, radius: 0.74, strength: 0.42),
      (x: 0.95, y: 0.66, radius: 0.71, strength: 0.28),
    ),
    BackdropScene.chats => (
      (x: 0.92, y: 0.07, radius: 0.77, strength: 0.38),
      (x: 0.0, y: 0.78, radius: 0.71, strength: 0.24),
    ),
    BackdropScene.nodes || BackdropScene.map => (
      (x: 0.41, y: 0.0, radius: 0.74, strength: 0.38),
      (x: 1.02, y: 0.85, radius: 0.71, strength: 0.24),
    ),
    BackdropScene.more => (
      (x: 0.82, y: 0.05, radius: 0.74, strength: 0.38),
      (x: 0.05, y: 0.71, radius: 0.71, strength: 0.24),
    ),
  };

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.page);
    final other = switch (scene) {
      BackdropScene.home || BackdropScene.chats => palette.second,
      _ => palette.third,
    };
    final (first, second) = _glows;
    _glow(canvas, size, first, palette.accent, 0);
    _glow(canvas, size, second, other, 0.35);
  }

  void _glow(Canvas canvas, Size size, _Glow g, Color colour, double offset) {
    final sway = math.sin((drift.value + offset) * 2 * math.pi);
    final centre = Offset(
      g.x * size.width + sway * 18,
      g.y * size.height + sway * 10,
    );
    final area = Rect.fromCircle(
      center: centre,
      radius: g.radius * size.shortestSide,
    );
    final strength = palette.dark ? g.strength : g.strength * 0.7;
    canvas.drawOval(
      area,
      Paint()
        ..shader = RadialGradient(
          colors: [
            colour.withValues(alpha: strength),
            colour.withValues(alpha: 0),
          ],
          stops: const [0, 0.7],
        ).createShader(area),
    );
  }

  @override
  bool shouldRepaint(GlowPainter old) =>
      old.scene != scene || old.palette != palette;
}

/// Tells tiles what they sit on, so they can choose how solid to be.
class BackdropGround extends InheritedWidget {
  const BackdropGround({
    super.key,
    required this.leather,
    required super.child,
  });

  /// Whether leather shows behind the tiles.
  final bool leather;

  /// [glass] as it is, or on leather the solid colour it makes over the
  /// page, so the grain never runs under text.
  static Color fill(BuildContext context, Color glass) {
    final ground = context.dependOnInheritedWidgetOfExactType<BackdropGround>();
    return ground?.leather ?? false
        ? Color.alphaBlend(glass, CorePalette.of(context).page)
        : glass;
  }

  @override
  bool updateShouldNotify(BackdropGround old) => old.leather != leather;
}
