// Themes as cards, the offer to go back to the theme's background, the
// picked chip in every theme, and the ground behind every page.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_background.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/appearance_screen.dart';
import 'package:notoryx_core/screens/background_layer.dart';
import 'package:notoryx_core/screens/page_ground.dart';
import 'package:notoryx_core/screens/theme_cards.dart';
import 'package:notoryx_core/theme/core_palette.dart';
import 'package:notoryx_core/widgets/backdrop.dart';
import 'package:notoryx_core/widgets/chip_icon.dart';

class _Fixed extends AppBackgroundNotifier {
  _Fixed(this.value);

  final AppBackground value;

  @override
  AppBackground build() => value;

  @override
  Future<void> set(AppBackground value) async => state = value;
}

void main() {
  Finder key(String name) => find.byKey(ValueKey(name));

  Future<ProviderContainer> show(
    WidgetTester tester,
    Widget home, {
    AppBackground background = const AppBackground(),
    ThemeData? theme,
    double textScale = 1,
    Size size = const Size(390, 2400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          appBackgroundProvider.overrideWith(() => _Fixed(background)),
          powerSaveProvider.overrideWith((ref) async => true),
        ],
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return ProviderScope.containerOf(tester.element(find.byWidget(home)));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('themes come first, two beside each other', (tester) async {
    final container = await show(tester, const AppearanceScreen());
    final first = tester.getTopLeft(key('theme-blackout'));
    final second = tester.getTopLeft(key('theme-tactical'));
    expect(first.dy, second.dy);
    expect(first.dx, lessThan(second.dx));
    expect(find.byType(ThemePicture), findsNWidgets(8));
    expect(
      first.dy,
      lessThan(tester.getTopLeft(find.byIcon(Icons.translate)).dy),
    );
    await tester.tap(key('theme-tactical'));
    await tester.pump();
    expect(container.read(appearanceProvider).theme, AppThemeChoice.tactical);
    // The theme's background is in use, so there is nothing to ask.
    expect(find.byType(AlertDialog), findsNothing);
    await close(tester);
  });

  testWidgets('offers the theme’s background when another covers it', (
    tester,
  ) async {
    final container = await show(
      tester,
      const AppearanceScreen(),
      background: const AppBackground(kind: BackgroundKind.solid),
    );
    await tester.tap(key('theme-tactical'));
    await tester.pumpAndSettle();
    await tester.tap(key('ground-keep'));
    await tester.pumpAndSettle();
    expect(container.read(appBackgroundProvider).isCustom, isTrue);
    await tester.tap(key('theme-nightOps'));
    await tester.pumpAndSettle();
    await tester.tap(key('ground-use-theme'));
    await tester.pumpAndSettle();
    expect(container.read(appBackgroundProvider).isCustom, isFalse);
    await close(tester);
  });

  for (final size in const [Size(360, 640), Size(720, 340)]) {
    testWidgets('theme cards fit $size with text twice as large', (
      tester,
    ) async {
      await show(tester, const AppearanceScreen(), size: size, textScale: 2);
      for (var i = 0; i < 10; i++) {
        await tester.drag(
          find.byType(ListView).first,
          const Offset(0, -250),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  }

  testWidgets('a picked chip is filled, and reads, in every theme', (
    tester,
  ) async {
    for (final choice in AppThemeChoice.values) {
      for (final brightness in Brightness.values) {
        final theme = themeFor(choice, brightness);
        final p = theme.extension<CorePalette>()!;
        await show(
          tester,
          Scaffold(
            body: FilterChip(
              avatar: const ChipIcon(Icons.star, picked: true),
              showCheckmark: false,
              label: const Text('Alice'),
              selected: true,
              onSelected: (_) {},
            ),
          ),
          theme: theme,
        );
        await tester.pumpAndSettle();
        final label = tester.element(find.text('Alice'));
        final ink = DefaultTextStyle.of(label).style.color!;
        expect(theme.chipTheme.selectedColor, p.accent);
        expect(
          contrastBetween(ink, p.accent),
          greaterThanOrEqualTo(4.5),
          reason: '$choice $brightness',
        );
        expect(tester.widget<Icon>(find.byIcon(Icons.star)).color, p.onAccent);
      }
    }
    await close(tester);
  });

  final grounds = grounded(themeFor(AppThemeChoice.nightOps, Brightness.dark));

  testWidgets('every page has the theme’s ground, once', (tester) async {
    await show(tester, const Scaffold(body: Text('flat')), theme: grounds);
    expect(find.byType(ThemeBackdrop), findsOneWidget);
    expect(
      Theme.of(tester.element(find.text('flat'))).scaffoldBackgroundColor,
      Colors.transparent,
    );
    await show(
      tester,
      const BackgroundLayer(child: Scaffold(body: Text('own'))),
      theme: grounds,
    );
    expect(find.byType(ThemeBackdrop), findsOneWidget);
    await close(tester);
  });

  testWidgets('a background of one’s own stays off pages not made for it', (
    tester,
  ) async {
    await show(
      tester,
      const Scaffold(body: Text('flat')),
      theme: grounds,
      background: const AppBackground(kind: BackgroundKind.solid),
    );
    expect(find.byType(ThemeBackdrop), findsNothing);
    expect(
      Theme.of(tester.element(find.text('flat'))).scaffoldBackgroundColor,
      grounds.scaffoldBackgroundColor,
    );
    await close(tester);
  });
}
