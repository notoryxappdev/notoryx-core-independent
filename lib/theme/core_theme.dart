/// Turns a [CorePalette] into the Material theme every widget reads.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import 'core_palette.dart';

/// Material's colour roles for [p].
///
/// `tertiary` is the palette's amber on purpose: screens use it for a fair
/// signal, partly blocked paths and mentions, between good and bad.
ColorScheme schemeOf(CorePalette p) {
  Color tinted(Color c) => Color.alphaBlend(c.withValues(alpha: 0.24), p.page);
  return ColorScheme(
    brightness: p.brightness,
    primary: p.accent,
    onPrimary: p.onAccent,
    primaryContainer: p.accentBox,
    onPrimaryContainer: p.ink,
    secondary: p.second,
    onSecondary: readableOn(p.second),
    secondaryContainer: p.secondBox,
    onSecondaryContainer: p.ink,
    tertiary: p.warn,
    onTertiary: readableOn(p.warn),
    tertiaryContainer: tinted(p.warn),
    onTertiaryContainer: p.ink,
    error: p.alert,
    onError: readableOn(p.alert),
    errorContainer: tinted(p.alert),
    onErrorContainer: p.ink,
    surface: p.page,
    onSurface: p.ink,
    onSurfaceVariant: p.muted,
    surfaceDim: p.page,
    surfaceBright: p.high,
    surfaceContainerLowest: p.page,
    surfaceContainerLow: p.raised,
    surfaceContainer: p.card,
    surfaceContainerHigh: Color.lerp(p.card, p.surface, 0.5),
    surfaceContainerHighest: p.surface,
    outline: p.muted,
    outlineVariant: p.line,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: p.ink,
    onInverseSurface: p.page,
    inversePrimary: p.accentBox,
    surfaceTint: Colors.transparent,
  );
}

/// The phone's own bars over [p]: dark icons on a light page, and light ones
/// on a dark page. Left alone, a see-through title bar gets light icons.
SystemUiOverlayStyle systemBarsFor(CorePalette p) {
  final icons = p.dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: icons,
    // iPhones ask for the brightness behind the icons instead.
    statusBarBrightness: p.brightness,
    systemNavigationBarColor: p.page,
    systemNavigationBarIconBrightness: icons,
  );
}

/// The whole theme: colours, type, and the shape of every stock control.
ThemeData coreThemeData(CorePalette p, {ColorScheme? scheme}) {
  final colours = scheme ?? schemeOf(p);
  RoundedRectangleBorder rounded(double radius, [BorderSide? side]) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: side ?? BorderSide.none,
      );
  OutlineInputBorder field(Color colour, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: BorderSide(color: colour, width: width),
  );
  const label = TextStyle(
    fontFamily: CoreFonts.sans,
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );
  final base = ThemeData(colorScheme: colours, fontFamily: CoreFonts.sans);
  return base.copyWith(
    extensions: [p],
    scaffoldBackgroundColor: p.page,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: p.ink,
      systemOverlayStyle: systemBarsFor(p),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        color: p.ink,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      color: p.card,
      elevation: 0,
      shape: rounded(20),
      clipBehavior: Clip.antiAlias,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.card,
      surfaceTintColor: Colors.transparent,
      shape: rounded(24),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.raised,
      modalBackgroundColor: p.raised,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(iconColor: p.muted, textColor: p.ink),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: p.card,
      border: field(p.line, 1),
      enabledBorder: field(p.line, 1),
      focusedBorder: field(p.accent, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: rounded(16), textStyle: label),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        shape: rounded(16),
        side: BorderSide(color: p.lineStrong),
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: rounded(12), textStyle: label),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.accent,
      foregroundColor: p.onAccent,
      elevation: 0,
      highlightElevation: 0,
      shape: rounded(20),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: p.card,
      selectedColor: p.accent,
      checkmarkColor: p.onAccent,
      side: BorderSide(color: p.line),
      shape: const StadiumBorder(),
      labelStyle: label.copyWith(
        fontSize: 13.5,
        color: WidgetStateColor.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) &&
                  !states.contains(WidgetState.disabled)
              ? p.onAccent
              : p.ink,
        ),
      ),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: p.alert,
      textColor: readableOn(p.alert),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.high,
      contentTextStyle: TextStyle(
        fontFamily: CoreFonts.sans,
        color: p.ink,
        fontSize: 14,
      ),
      actionTextColor: p.accent,
      shape: rounded(16),
    ),
  );
}
