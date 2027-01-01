/// The colours, spacing and type every NOTORYX screen draws with.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/signal_scale.dart';

/// Gaps between and around things, in logical pixels.
abstract final class Gap {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;

  /// The page edge.
  static const lg = 16.0;
  static const xl = 24.0;
}

/// The typefaces that ship with the app.
abstract final class CoreFonts {
  static const sans = 'Inter';
  static const mono = 'JetBrains Mono';
}

/// From this width a page splits into two columns.
const wideLayout = 840.0;

/// Every colour one theme defines. Read it with [CorePalette.of].
///
/// It travels with [ThemeData], so a screen inside a `Theme` override, or a
/// test, gets the palette it was given rather than a global one.
@immutable
class CorePalette extends ThemeExtension<CorePalette> {
  const CorePalette({
    required this.brightness,
    required this.page,
    required this.raised,
    required this.card,
    required this.surface,
    required this.high,
    required this.line,
    required this.lineStrong,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.onAccent,
    required this.second,
    required this.third,
    required this.signal,
    required this.warn,
    required this.alert,
    required this.mine,
    required this.onMine,
    required this.mineEdge,
    required this.accentBox,
    required this.secondBox,
    this.leather = false,
  });

  /// A whole palette from a theme's few defining colours. Surfaces and
  /// lines step from [page] toward [surface]; softer text sits between
  /// [ink] and [muted].
  factory CorePalette.from({
    required Brightness brightness,
    required Color page,
    required Color surface,
    required Color ink,
    required Color muted,
    required Color accent,
    required Color onAccent,
    required Color second,
    required Color third,
    required Color signal,
    required Color warn,
    required Color alert,
    required Color mine,
    required Color onMine,
    required Color accentBox,
    required Color secondBox,
    Color? mineEdge,
    Color? faint,
    bool leather = false,
  }) {
    Color between(Color a, Color b, double t) => Color.lerp(a, b, t)!;
    return CorePalette(
      brightness: brightness,
      page: page,
      raised: between(page, surface, 0.25),
      card: between(page, surface, 0.5),
      surface: surface,
      high: between(surface, ink, 0.08),
      line: between(surface, ink, 0.16),
      lineStrong: between(surface, ink, 0.32),
      ink: ink,
      inkSoft: between(ink, muted, 0.45),
      muted: muted,
      faint: faint ?? between(muted, page, 0.12),
      accent: accent,
      onAccent: onAccent,
      second: second,
      third: third,
      signal: signal,
      warn: warn,
      alert: alert,
      mine: mine,
      onMine: onMine,
      mineEdge: mineEdge ?? accent,
      accentBox: accentBox,
      secondBox: secondBox,
      leather: leather,
    );
  }

  /// A palette for a theme that is only a Material [scheme], such as the
  /// one that follows the phone.
  factory CorePalette.fromScheme(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    // Plain text sits on the filled box, so a container too close to the
    // text colour gives way to a light tint of the accent.
    final box =
        contrastBetween(scheme.onSurface, scheme.primaryContainer) >= 4.5
        ? scheme.primaryContainer
        : Color.lerp(scheme.surface, scheme.primary, 0.2)!;
    return CorePalette.from(
      brightness: scheme.brightness,
      page: scheme.surface,
      surface: scheme.surfaceContainerHighest,
      ink: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
      accent: scheme.primary,
      onAccent: scheme.onPrimary,
      second: scheme.secondary,
      third: scheme.tertiary,
      signal: dark ? const Color(0xFF7FD69A) : const Color(0xFF1E6B3F),
      warn: dark ? const Color(0xFFFFC95C) : const Color(0xFF7A4A00),
      alert: scheme.error,
      mine: scheme.primaryContainer,
      onMine: scheme.onPrimaryContainer,
      accentBox: box,
      secondBox: scheme.secondaryContainer,
    );
  }

  final Brightness brightness;

  /// Surfaces, from the page itself to the most raised.
  final Color page, raised, card, surface, high;
  final Color line, lineStrong;

  /// Text, strongest to faintest.
  final Color ink, inkSoft, muted, faint;
  final Color accent, onAccent;

  /// Two more hues, so a theme isn't one accent on grey. Never for status.
  final Color second, third;

  /// Good, fair and bad. [alert] is always a red or vermilion.
  final Color signal, warn, alert;

  /// Your own chat bubbles.
  final Color mine, onMine, mineEdge;

  /// Filled containers.
  final Color accentBox, secondBox;

  /// Whether the page is black leather instead of a flat colour and glow.
  final bool leather;

  bool get dark => brightness == Brightness.dark;

  /// The palette in use at [context].
  static CorePalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<CorePalette>() ??
        CorePalette.fromScheme(theme.colorScheme);
  }

  /// The hue for item [index], so neighbours in a list differ.
  Color hue(int index) => [accent, second, third, signal][index % 4];

  /// How a signal-to-noise ratio in dB rates.
  Color snr(double db) => switch (SignalGrade.of(db)) {
    SignalGrade.good => signal,
    SignalGrade.fair => warn,
    SignalGrade.poor => alert,
  };

  /// A battery's colour: only a low one stands out.
  Color battery(int? percent) => switch (percent) {
    null => faint,
    <= 15 => alert,
    <= 30 => warn,
    _ => ink,
  };

  /// The see-through fill of a tile on the page.
  Color glass(double strength) => dark
      ? Colors.white.withValues(alpha: strength)
      : surface.withValues(alpha: 0.6);

  /// Fixed-width text, for readings and names of things.
  static TextStyle mono({
    double size = 13,
    FontWeight weight = FontWeight.w500,
    Color? color,
  }) => TextStyle(
    fontFamily: CoreFonts.mono,
    fontSize: size,
    fontWeight: weight,
    color: color,
  );

  @override
  CorePalette copyWith() => this;

  @override
  CorePalette lerp(CorePalette? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// Black or white, whichever reads better on [background].
Color readableOn(Color background) =>
    contrastBetween(background, Colors.black) >=
        contrastBetween(background, Colors.white)
    ? Colors.black
    : Colors.white;

/// The contrast ratio between two solid colours, 1 to 21.
double contrastBetween(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// BLACKOUT: matte black, charcoal, steel and frost, on leather.
final blackoutPalette = CorePalette.from(
  brightness: Brightness.dark,
  page: const Color(0xFF080808),
  surface: const Color(0xFF242424),
  ink: const Color(0xFFE8E8E8),
  muted: const Color(0xFF9A9A9A),
  accent: const Color(0xFFE8E8E8),
  onAccent: const Color(0xFF080808),
  second: const Color(0xFFB4B4B4),
  third: const Color(0xFF9C9C9C),
  signal: const Color(0xFF5FD98A),
  warn: const Color(0xFFFFC83D),
  alert: const Color(0xFFFF5A4E),
  mine: const Color(0xFFF2F2F2),
  onMine: const Color(0xFF080808),
  mineEdge: const Color(0xFFF2F2F2),
  accentBox: const Color(0xFF363636),
  secondBox: const Color(0xFF2E2E2E),
  leather: true,
);

/// Tactical: olive, gunmetal, forest and earth.
final tacticalPalette = CorePalette.from(
  brightness: Brightness.dark,
  page: const Color(0xFF171C19),
  surface: const Color(0xFF303B32),
  ink: const Color(0xFFE4E9DC),
  muted: const Color(0xFFB4BEAA),
  accent: const Color(0xFFA8BA79),
  onAccent: const Color(0xFF141A0E),
  second: const Color(0xFF8FB584),
  third: const Color(0xFFC9AE73),
  signal: const Color(0xFF8FD18A),
  warn: const Color(0xFFE6C55A),
  alert: const Color(0xFFF06A55),
  mine: const Color(0xFF3E4A2A),
  onMine: const Color(0xFFE4E9DC),
  accentBox: const Color(0xFF3E4A2A),
  secondBox: const Color(0xFF3F4F38),
);

/// Okabe-Ito: accents and status from the colour-blind safe set.
final okabeItoPalette = CorePalette.from(
  brightness: Brightness.dark,
  page: const Color(0xFF161A20),
  surface: const Color(0xFF343C48),
  ink: const Color(0xFFFFFFFF),
  muted: const Color(0xFFC3CBD5),
  accent: const Color(0xFF56B4E9),
  onAccent: const Color(0xFF000000),
  second: const Color(0xFFE69F00),
  third: const Color(0xFFD694B9),
  signal: const Color(0xFF33B08A),
  warn: const Color(0xFFF0E442),
  alert: const Color(0xFFF07A3A),
  mine: const Color(0xFF0072B2),
  onMine: const Color(0xFFFFFFFF),
  accentBox: const Color(0xFF0072B2),
  secondBox: const Color(0xFF5A4110),
);

/// Night Ops: near black with dim reds, for keeping night vision.
final nightOpsPalette = CorePalette.from(
  brightness: Brightness.dark,
  page: const Color(0xFF080808),
  surface: const Color(0xFF251010),
  ink: const Color(0xFFF3D6D3),
  muted: const Color(0xFFC9A09B),
  accent: const Color(0xFFE0574D),
  onAccent: const Color(0xFF1A0503),
  second: const Color(0xFFE07A6E),
  third: const Color(0xFFF3A29A),
  signal: const Color(0xFFE08A7E),
  warn: const Color(0xFFFF8A5C),
  alert: const Color(0xFFFF3B30),
  mine: const Color(0xFF3A1412),
  onMine: const Color(0xFFF3D6D3),
  mineEdge: const Color(0xFF852722),
  accentBox: const Color(0xFF5A1A16),
  secondBox: const Color(0xFF852722),
);

/// Rose Gold: deep plum with rose gold, blush and orchid.
final roseGoldPalette = CorePalette.from(
  brightness: Brightness.dark,
  page: const Color(0xFF160B14),
  surface: const Color(0xFF3A2033),
  ink: const Color(0xFFF8E9E6),
  muted: const Color(0xFFD0AEB2),
  accent: const Color(0xFFE8B4A0),
  onAccent: const Color(0xFF2A1018),
  second: const Color(0xFFE29BB5),
  third: const Color(0xFFC9A0DC),
  signal: const Color(0xFF7FD6A0),
  warn: const Color(0xFFFFD27A),
  alert: const Color(0xFFFF6257),
  mine: const Color(0xFF7A2F4F),
  onMine: const Color(0xFFFFFFFF),
  accentBox: const Color(0xFF6A2C48),
  secondBox: const Color(0xFF4F2A44),
);

/// Bubblegum: candy pink, and the one light theme of the set. Its alert is
/// a deep red so an SOS stays apart from the pinks.
final bubblegumPalette = CorePalette.from(
  brightness: Brightness.light,
  page: const Color(0xFFFFE3F0),
  surface: const Color(0xFFFFC9E2),
  ink: const Color(0xFF430826),
  muted: const Color(0xFF74204A),
  accent: const Color(0xFFB80F5C),
  onAccent: const Color(0xFFFFFFFF),
  second: const Color(0xFF7A2FB0),
  third: const Color(0xFF0A6480),
  signal: const Color(0xFF1E6B3F),
  warn: const Color(0xFF7A4A00),
  alert: const Color(0xFFB3101A),
  mine: const Color(0xFFFF7ABD),
  onMine: const Color(0xFF3D0522),
  mineEdge: const Color(0xFFFF5CAB),
  accentBox: const Color(0xFFFFA8D2),
  secondBox: const Color(0xFFE9D0F7),
  faint: const Color(0xFF74204A),
);
