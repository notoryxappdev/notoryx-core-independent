/// The app's theme and chat text size, kept in the database.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../theme/core_theme.dart';
import 'connection.dart';

/// The themes on offer. [blackout] is the default.
enum AppThemeChoice {
  blackout,
  tactical,
  okabeIto,
  nightOps,
  roseGold,
  bubblegum,
  automatic,
  highContrast;

  /// The choice saved as [name]. Themes that were renamed open as the one
  /// that took their place; anything else unknown opens as [blackout].
  static AppThemeChoice fromName(String? name) => switch (name) {
    'trail' => tactical,
    'colourSafe' => okabeIto,
    _ => values.asNameMap()[name] ?? blackout,
  };

  /// The theme's name. The six with a look of their own keep the same name
  /// in every language.
  String label(AppLocalizations l10n) => switch (this) {
    blackout => l10n.themeBlackout,
    tactical => 'Tactical',
    okabeIto => 'Okabe-Ito',
    nightOps => 'Night Ops',
    roseGold => 'Rose Gold',
    bubblegum => 'Bubblegum',
    automatic => l10n.themeAutomatic,
    highContrast => l10n.themeHighContrast,
  };

  /// One line on what the theme looks like.
  String description(AppLocalizations l10n) => switch (this) {
    blackout => l10n.themeBlackoutNote,
    tactical => l10n.themeTacticalNote,
    okabeIto => l10n.themeOkabeItoNote,
    nightOps => l10n.themeNightOpsNote,
    roseGold => l10n.themeRoseGoldNote,
    bubblegum => l10n.themeBubblegumNote,
    automatic => l10n.themeAutomaticNote,
    highContrast => l10n.themeHighContrastNote,
  };

  /// This theme's own palette, or null for one that follows the phone's
  /// light or dark mode.
  CorePalette? get palette => switch (this) {
    blackout => blackoutPalette,
    tactical => tacticalPalette,
    okabeIto => okabeItoPalette,
    nightOps => nightOpsPalette,
    roseGold => roseGoldPalette,
    bubblegum => bubblegumPalette,
    automatic || highContrast => null,
  };

  /// Whether the phone's light or dark mode decides, or this theme does.
  ThemeMode get mode => switch (palette?.brightness) {
    null => ThemeMode.system,
    Brightness.dark => ThemeMode.dark,
    Brightness.light => ThemeMode.light,
  };
}

/// The colours for [choice]. [brightness] only matters to the themes that
/// follow the phone.
ColorScheme schemeFor(AppThemeChoice choice, Brightness brightness) {
  if (choice.palette case final palette?) return schemeOf(palette);
  return switch ((choice, brightness)) {
    // Flutter's dark version pairs its error colours too weakly for text.
    (AppThemeChoice.highContrast, Brightness.dark) =>
      const ColorScheme.highContrastDark().copyWith(
        error: const Color(0xFFFFB4AB),
        onError: Colors.black,
      ),
    (AppThemeChoice.highContrast, Brightness.light) =>
      const ColorScheme.highContrastLight(),
    _ => ColorScheme.fromSeed(
      seedColor: const Color(0xFFE8721C),
      brightness: brightness,
    ),
  };
}

/// The whole app theme for [choice] in [brightness].
ThemeData themeFor(AppThemeChoice choice, Brightness brightness) {
  if (choice.palette case final palette?) return coreThemeData(palette);
  final scheme = schemeFor(choice, brightness);
  return coreThemeData(CorePalette.fromScheme(scheme), scheme: scheme);
}

/// The themes and chat text size in use. [darkTheme] is what was last chosen
/// for the phone's dark mode, also while [darkOn] is off.
typedef Appearance = ({
  AppThemeChoice theme,
  double chatScale,
  bool darkOn,
  AppThemeChoice darkTheme,
});

const themeSetting = 'app_theme';
const chatScaleSetting = 'chat_text_scale';

/// '1' while the phone's dark mode has a theme of its own.
const darkThemeOnSetting = 'app_theme_dark_on';
const darkThemeSetting = 'app_theme_dark';

/// The smallest and largest chat text, as multiples of the normal size, and
/// how far one press of a button goes.
const chatScaleMin = 0.8;
const chatScaleMax = 1.8;
const chatScaleStep = 0.1;

/// [scale] within the limits, in steps of a twentieth so that small finger
/// movements don't redraw the chat all the time.
double tidyChatScale(double scale) => scale.isFinite
    ? (scale * 20).round().clamp(
            (chatScaleMin * 20).round(),
            (chatScaleMax * 20).round(),
          ) /
          20
    : 1;

/// The theme dark mode starts with next to [main].
AppThemeChoice firstDarkTheme(AppThemeChoice main) =>
    main == AppThemeChoice.nightOps
    ? AppThemeChoice.blackout
    : AppThemeChoice.nightOps;

/// The app's theme while the phone is in light mode and in dark mode, and
/// which of the two shows.
({ThemeData light, ThemeData dark, ThemeMode mode}) appThemes(Appearance a) => (
  light: themeFor(a.theme, Brightness.light),
  dark: themeFor(a.darkOn ? a.darkTheme : a.theme, Brightness.dark),
  mode: a.darkOn ? ThemeMode.system : a.theme.mode,
);

final appearanceProvider = NotifierProvider<AppearanceNotifier, Appearance>(
  AppearanceNotifier.new,
);

class AppearanceNotifier extends Notifier<Appearance> {
  /// Whether a theme was ever chosen for dark mode.
  bool _darkChosen = false;

  @override
  Appearance build() {
    unawaited(_load());
    return (
      theme: AppThemeChoice.blackout,
      chatScale: 1.0,
      darkOn: false,
      darkTheme: AppThemeChoice.nightOps,
    );
  }

  Future<void> _load() async {
    final store = ref.read(storeProvider);
    final theme = AppThemeChoice.fromName(await store.setting(themeSetting));
    final scale = double.tryParse(await store.setting(chatScaleSetting) ?? '');
    final darkOn = await store.setting(darkThemeOnSetting) == '1';
    final dark = await store.setting(darkThemeSetting);
    if (!ref.mounted) return;
    _darkChosen = dark != null;
    state = (
      theme: theme,
      chatScale: scale == null ? state.chatScale : tidyChatScale(scale),
      darkOn: darkOn,
      darkTheme: dark == null
          ? firstDarkTheme(theme)
          : AppThemeChoice.fromName(dark),
    );
  }

  Appearance _with({
    AppThemeChoice? theme,
    double? chatScale,
    bool? darkOn,
    AppThemeChoice? darkTheme,
  }) => (
    theme: theme ?? state.theme,
    chatScale: chatScale ?? state.chatScale,
    darkOn: darkOn ?? state.darkOn,
    darkTheme: darkTheme ?? state.darkTheme,
  );

  Future<void> setTheme(AppThemeChoice theme) async {
    state = _with(theme: theme);
    await ref.read(storeProvider).saveSetting(themeSetting, theme.name);
  }

  /// Gives the phone's dark mode a theme of its own, or stops that. The
  /// theme chosen for it is kept for the next time.
  Future<void> setDarkOn(bool on) async {
    final dark = _darkChosen ? state.darkTheme : firstDarkTheme(state.theme);
    state = _with(darkOn: on, darkTheme: dark);
    final store = ref.read(storeProvider);
    if (!on) return store.removeSetting(darkThemeOnSetting);
    await setDarkTheme(dark);
    await store.saveSetting(darkThemeOnSetting, '1');
  }

  Future<void> setDarkTheme(AppThemeChoice theme) async {
    _darkChosen = true;
    state = _with(darkTheme: theme);
    await ref.read(storeProvider).saveSetting(darkThemeSetting, theme.name);
  }

  /// Shows chat text at [scale] without keeping it yet, while two fingers
  /// are still moving.
  void tryChatScale(double scale) =>
      state = _with(chatScale: tidyChatScale(scale));

  Future<void> setChatScale(double scale) async {
    final tidy = tidyChatScale(scale);
    state = _with(chatScale: tidy);
    await ref.read(storeProvider).saveSetting(chatScaleSetting, '$tidy');
  }
}
