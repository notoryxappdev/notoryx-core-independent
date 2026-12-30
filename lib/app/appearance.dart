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

/// The theme and chat text size in use.
typedef Appearance = ({AppThemeChoice theme, double chatScale});

const themeSetting = 'app_theme';
const chatScaleSetting = 'chat_text_scale';

/// The chat text sizes on offer, as multiples of the normal size.
const chatScales = [0.85, 1.0, 1.15, 1.3, 1.5, 1.8];

final appearanceProvider = NotifierProvider<AppearanceNotifier, Appearance>(
  AppearanceNotifier.new,
);

class AppearanceNotifier extends Notifier<Appearance> {
  @override
  Appearance build() {
    unawaited(_load());
    return (theme: AppThemeChoice.blackout, chatScale: 1.0);
  }

  Future<void> _load() async {
    final store = ref.read(storeProvider);
    final theme = await store.setting(themeSetting);
    final scale = await store.setting(chatScaleSetting);
    if (!ref.mounted) return;
    state = (
      theme: AppThemeChoice.fromName(theme),
      chatScale: double.tryParse(scale ?? '') ?? state.chatScale,
    );
  }

  Future<void> setTheme(AppThemeChoice theme) async {
    state = (theme: theme, chatScale: state.chatScale);
    await ref.read(storeProvider).saveSetting(themeSetting, theme.name);
  }

  Future<void> setChatScale(double scale) async {
    state = (theme: state.theme, chatScale: scale);
    await ref.read(storeProvider).saveSetting(chatScaleSetting, '$scale');
  }
}
