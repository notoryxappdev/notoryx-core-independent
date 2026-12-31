// Chat text size: two fingers, and the buttons that do the same.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/appearance_screen.dart';
import 'package:notoryx_core/widgets/chat_zoom.dart';

void main() {
  late MeshDatabase db;
  late MeshStore store;
  late ProviderContainer container;
  final scroll = ScrollController();

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(WidgetTester tester, Widget home) async {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    container.listen(appearanceProvider, (_, _) {});
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
  }

  double scale() => container.read(appearanceProvider).chatScale;
  Future<String?> saved(WidgetTester tester) =>
      tester.runAsync<String?>(() => store.setting(chatScaleSetting));

  Widget chat() => Scaffold(
    body: ChatZoom(
      child: ListView.builder(
        controller: scroll,
        itemExtent: 60,
        itemCount: 60,
        itemBuilder: (_, i) => Text('line $i'),
      ),
    ),
  );

  testWidgets('two fingers change it, and it is saved when they lift', (
    tester,
  ) async {
    await open(tester, chat());
    final a = await tester.startGesture(const Offset(300, 300), pointer: 1);
    final b = await tester.startGesture(const Offset(400, 300), pointer: 2);
    await a.moveBy(const Offset(-20, 0));
    await b.moveBy(const Offset(20, 0));
    await tester.pump();
    expect(scale(), closeTo(1.4, 0.051));
    expect(await saved(tester), isNull);
    await b.moveBy(const Offset(300, 0));
    await tester.pump();
    expect(scale(), chatScaleMax);
    await a.up();
    await b.up();
    await settle(tester);
    expect(await saved(tester), '1.8');
    expect(scroll.offset, 0, reason: 'the list stayed where it was');

    // One finger still scrolls.
    await tester.drag(find.text('line 5'), const Offset(0, -200));
    await tester.pump();
    expect(scroll.offset, greaterThan(100));
    expect(scale(), chatScaleMax);
    await close(tester);
  });

  testWidgets('one still finger and one moving up or down is a pinch too', (
    tester,
  ) async {
    await open(tester, chat());
    await tester.startGesture(const Offset(300, 200), pointer: 1);
    final b = await tester.startGesture(const Offset(300, 300), pointer: 2);
    for (var i = 0; i < 10; i++) {
      await b.moveBy(const Offset(0, 5));
    }
    await tester.pump();
    expect(scroll.offset, 0);
    expect(scale(), closeTo(1.5, 0.11));
    await close(tester);
  });

  testWidgets('the buttons work, also from the keyboard, and are named', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, chat());
    await tester.tap(find.byTooltip('Text size'));
    await tester.pump();
    await tester.tap(find.byTooltip('Larger text'));
    await settle(tester);
    expect(scale(), 1.1);
    expect(find.bySemanticsLabel('110 percent'), findsOneWidget);
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(const ValueKey('zoom-smaller')),
          matching: find.byType(Icon),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
    }
    expect(scale(), chatScaleMin, reason: 'and no further');
    expect(await saved(tester), '0.8');

    // Tapping twice doesn't put it back; the button for that does.
    await tester.tapAt(const Offset(200, 300));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(200, 300));
    await settle(tester);
    expect(scale(), chatScaleMin);
    await tester.tap(find.byTooltip('Normal text size'));
    await settle(tester);
    expect(scale(), 1);
    for (final key in ['smaller', 'larger', 'close']) {
      final size = tester.getSize(find.byKey(ValueKey('zoom-$key')));
      expect(size.shortestSide, greaterThanOrEqualTo(44), reason: key);
    }
    await tester.tap(find.byTooltip('Close text size'));
    await tester.pump();
    expect(find.byTooltip('Larger text'), findsNothing);
    semantics.dispose();
    await close(tester);
  });

  testWidgets('dark mode gets a theme of its own on the Appearance page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester, const AppearanceScreen());
    const list = ValueKey('dark-theme-tactical');
    expect(find.byKey(list), findsNothing);
    await tester.tap(find.byKey(const ValueKey('dark-theme')));
    await settle(tester);
    await tester.tap(find.byKey(list));
    await settle(tester);
    final look = container.read(appearanceProvider);
    expect(look.darkOn, isTrue);
    expect(look.darkTheme, AppThemeChoice.tactical);
    expect(look.theme, AppThemeChoice.blackout);
    await tester.tap(find.byKey(const ValueKey('dark-theme')));
    await settle(tester);
    expect(find.byKey(list), findsNothing);
    expect(
      container.read(appearanceProvider).darkTheme,
      AppThemeChoice.tactical,
    );
    await close(tester);
  });
}
