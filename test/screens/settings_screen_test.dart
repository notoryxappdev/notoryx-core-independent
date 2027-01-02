// The Settings page: a few groups, a search that opens the right row, and
// nothing left out of All settings.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/about.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo_mode.dart';
import 'package:notoryx_core/app/troubleshooting.dart';
import 'package:notoryx_core/app/whats_new.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/diagnostics_screen.dart';
import 'package:notoryx_core/screens/internet_use_screen.dart';
import 'package:notoryx_core/screens/network_stats_tile.dart';
import 'package:notoryx_core/screens/radio_settings_screen.dart';
import 'package:notoryx_core/screens/setting_catalog.dart';
import 'package:notoryx_core/screens/settings_screen.dart';
import 'package:notoryx_core/screens/support_file_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';
import 'package:notoryx_core/screens/troubleshooting_screen.dart';
import 'package:notoryx_core/screens/updates_screen.dart';
import 'package:notoryx_core/screens/whats_new_screen.dart';

import '../support/connected_app.dart';
import '../support/scripted_radio.dart';

final en = lookupAppLocalizations(const Locale('en'));

/// A radio that has everything, so every setting is there to be found.
void _ableRadio(ScriptedRadio radio) {
  radio
    ..versionCode = 14
    ..areaLimits = true
    ..customSettings['gps'] = '1';
}

final _version = appVersionProvider.overrideWith(
  (ref) => (name: 'App', version: '0.1.0-test.59', build: '59'),
);

Finder _row(String id) => find.byKey(ValueKey('setting-$id'));

void main() {
  test('every setting has its own id, and every group has some', () {
    final ids = [for (final s in allSettings) s.id];
    expect(ids.toSet(), hasLength(ids.length));
    for (final group in SettingGroup.values) {
      expect(allSettings.any((s) => s.group == group), isTrue);
    }
    // What the long page is said to have must be real settings.
    expect(
      {...onLongPage, ...onLongPageOffline}.difference(ids.toSet()),
      isEmpty,
    );
  });

  test('the search looks at every word, in any order', () {
    final power = allSettings.firstWhere((s) => s.id == 'power');
    expect(power.matches(en, 'transmit'), isTrue);
    expect(power.matches(en, 'power radio'), isTrue);
    expect(power.matches(en, 'power chats'), isFalse);
  });

  testWidgets('every row the search offers is really found on its page', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      prepare: _ableRadio,
      overrides: [_version],
      home: (_) => const Scaffold(body: Text('start')),
    );
    final rows = [
      for (final s in allSettings)
        if (s.isRow) s,
    ];
    expect(rows.length, greaterThan(20));
    for (final s in rows) {
      s.open(tester.element(find.text('start')));
      await app.settle(16);
      expect(
        find.byKey(const ValueKey('setting-spot')),
        findsOneWidget,
        reason: s.id,
      );
      final spot = tester.getRect(find.byKey(const ValueKey('setting-spot')));
      expect(spot.top, greaterThanOrEqualTo(0), reason: s.id);
      expect(spot.bottom, lessThanOrEqualTo(600), reason: s.id);
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(const ValueKey('setting-spot')), findsNothing);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await app.settle();
    }
    await app.close();
  });

  testWidgets('groups open their settings', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      overrides: [_version],
      home: (_) => const SettingsScreen(),
    );
    for (final group in SettingGroup.values) {
      await app.tap(find.byKey(ValueKey('settings-group-${group.name}')));
      expect(find.text(group.title(en)), findsWidgets);
      final context = tester.element(find.byType(SettingGroupScreen));
      final here = ProviderScope.containerOf(context)
          .read(usableSettingsProvider)
          .where((s) => s.group == group);
      for (final s in here) {
        expect(find.text(s.title(en)), findsWidgets, reason: s.id);
      }
      await tester.pageBack();
      await app.settle();
    }
    await app.close();
  });

  testWidgets('searching finds one setting and opens it at its row', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      overrides: [_version],
      home: (_) => const SettingsScreen(),
    );
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'Transmit POWER',
    );
    await app.settle();
    expect(find.byKey(const ValueKey('settings-all')), findsNothing);
    await app.tap(_row('power'));
    expect(find.byType(RadioSettingsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('setting-spot')), findsOneWidget);
    // Leaving while the line is still drawn must be fine.
    await tester.pageBack();
    await app.settle();
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'zzzz',
    );
    await app.settle();
    expect(find.text(en.setgNone), findsOneWidget);
    await app.close();
  });

  testWidgets('without a radio, its settings say what they need', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      overrides: [_version],
      home: (_) => const SettingGroupScreen(SettingGroup.radio),
    );
    await app.setConnected(false);
    final power = tester.widget<ListTile>(_row('power'));
    expect(power.enabled, isFalse);
    expect((power.subtitle! as Text).data, en.connectARadioToUseThis);
    await app.close();
  });

  for (final connected in [true, false]) {
    testWidgets(
      'All settings has everything, ${connected ? 'connected' : 'offline'}',
      (tester) async {
        tester.view.physicalSize = const Size(800, 12000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final app = await ConnectedApp.open(
          tester,
          prepare: _ableRadio,
          overrides: [_version],
          home: (_) => const RadioSettingsScreen(),
        );
        if (!connected) await app.setConnected(false);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(RadioSettingsScreen)),
        );
        for (final s in container.read(usableSettingsProvider)) {
          // A row of another page is reached through that page.
          if (s.isRow) continue;
          expect(
            find.text(s.title(en)),
            findsWidgets,
            reason: '${s.id} is missing',
          );
        }
        // Nothing twice.
        expect(find.text(en.backupAndRestore), findsOneWidget);
        expect(find.text(en.keepChannelMessages), findsOneWidget);
        expect(find.text(en.refreshRate), findsOneWidget);
        await app.close();
      },
    );
  }

  testWidgets('the cover leaves out what would give the person away', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      overrides: [_version],
      home: (_) => const SettingGroupScreen(SettingGroup.backup),
    );
    expect(_row('backup'), findsOneWidget);
    ProviderScope.containerOf(tester.element(find.byType(SettingGroupScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(_row('backup'), findsNothing);
    expect(_row('app-lock'), findsNothing);
    await app.close();
  });

  /// Whether the page on screen has a row for tool [id].
  bool shows(String id) => [
    'setting-$id',
    'settings-$id',
    'offline-$id',
    'more-$id',
  ].any((key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty);

  testWidgets('search and groups offer nothing the cover hides', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      prepare: _ableRadio,
      overrides: [_version],
      home: (_) => const SettingsScreen(),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsScreen)),
    );
    final search = find.byKey(const ValueKey('settings-search'));
    final known = {for (final s in allSettings) s.id};
    for (final covered in [false, true]) {
      if (covered) container.read(coverModeProvider.notifier).raise();
      var looked = 0;
      for (final id in coverHiddenTools) {
        final tool = allTools.firstWhere((t) => t.id == id);
        await tester.enterText(search, tool.title(en));
        await app.settle(4);
        expect(shows(id), !covered && known.contains(id), reason: id);
        if (known.contains(id)) looked++;
      }
      expect(looked, greaterThan(5));
      await tester.enterText(search, '');
      await app.settle(4);
      // A group with nothing left in it would be a giveaway too.
      expect(
        find.byKey(const ValueKey('settings-group-backup')),
        covered ? findsNothing : findsOneWidget,
      );
    }
    await app.close();
  });

  for (final connected in [true, false]) {
    testWidgets('the long page leaves out whatever is hidden, '
        '${connected ? 'connected' : 'offline'}', (tester) async {
      tester.view.physicalSize = const Size(800, 12000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Any tool can be hidden one day, so each takes its turn.
      final tools = {for (final t in allTools) t.id};
      var hidden = <String>{};
      final app = await ConnectedApp.open(
        tester,
        prepare: _ableRadio,
        overrides: [
          _version,
          hiddenSettingsProvider.overrideWith((ref) => hidden),
        ],
        home: (_) => const RadioSettingsScreen(),
      );
      if (!connected) await app.setConnected(false);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(RadioSettingsScreen)),
      );
      final usable = {
        for (final s in container.read(usableSettingsProvider)) s.id,
      };
      final onPage = tools.where(shows).toSet();
      expect(
        onPage,
        containsAll(usable.intersection(tools)),
        reason: 'a row without its id in its key can’t be hidden',
      );
      for (final ids in [
        coverHiddenTools,
        for (final id in onPage) {id},
      ]) {
        hidden = ids;
        container.invalidate(hiddenSettingsProvider);
        await app.settle(2);
        expect(tools.where(shows).toSet(), onPage.difference(ids));
      }
      await app.close();
    });
  }

  testWidgets('the demo leaves its own out, everywhere', (tester) async {
    tester.view.physicalSize = const Size(800, 12000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      prepare: _ableRadio,
      overrides: [_version, demoModeProvider.overrideWithValue(true)],
      home: (_) => const RadioSettingsScreen(),
    );
    expect(shows('filters'), isTrue);
    expect(demoHiddenSettings.where(shows), isEmpty);
    expect(find.byType(NetworkStatsShareTile), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(RadioSettingsScreen)),
    );
    final usable = {
      for (final s in container.read(usableSettingsProvider)) s.id,
    };
    expect(usable.intersection(demoHiddenSettings), isEmpty);
    await app.close();
  });

  testWidgets('the cover really hides them on the long page', (tester) async {
    tester.view.physicalSize = const Size(800, 12000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      prepare: _ableRadio,
      overrides: [_version],
      home: (_) => const RadioSettingsScreen(),
    );
    expect(coverHiddenTools.where(shows), isNotEmpty);
    expect(find.textContaining('0 of 3 channels'), findsNothing);
    ProviderScope.containerOf(tester.element(find.byType(RadioSettingsScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(coverHiddenTools.where(shows), isEmpty);
    final l10n = tester.element(find.byType(RadioSettingsScreen)).l10n;
    expect(find.textContaining(l10n.channelsOfMax(0, 3)), findsOneWidget);
    await app.close();
  });

  final pages = <String, Widget Function()>{
    'settings': () => const SettingsScreen(),
    'a group': () => const SettingGroupScreen(SettingGroup.chats),
    'diagnostics': () => const DiagnosticsScreen(),
    'support file': () => const SupportFileScreen(),
    'troubleshooting': () => const TroubleshootingScreen(),
    'a problem': () => const TroubleScreen(Trouble.hearNobody),
    'news': () => const WhatsNewScreen(),
    'updates': () => const UpdatesScreen(),
    'privacy': () => const InternetUseScreen(),
  };
  for (final MapEntry(key: name, value: page) in pages.entries) {
    testWidgets('$name is labelled, and fits a small phone with large text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final semantics = tester.ensureSemantics();
      final app = await ConnectedApp.open(
        tester,
        overrides: [
          _version,
          bluetoothAccessProvider.overrideWithValue(
            () async => BluetoothAccess.on,
          ),
        ],
        home: (_) => page(),
      );
      final list = find.byType(Scrollable).first;
      for (var i = 0; i < 12; i++) {
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await tester.drag(list, const Offset(0, -400));
        await app.settle(2);
      }
      semantics.dispose();
      await app.close();
    });
  }

  testWidgets('news has a mark after an update, until it is read', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      overrides: [_version],
      before: (app) => app.store.saveSetting(newsSeenSetting, '58'),
      home: (_) => const SettingsScreen(),
    );
    await app.scrollTo(find.byKey(const ValueKey('settings-news')));
    expect(find.byKey(const ValueKey('news-unread')), findsOneWidget);
    // The page never opens by itself.
    expect(find.text(en.newsInstalled), findsNothing);
    await app.tap(find.byKey(const ValueKey('settings-news')));
    // Newer versions stand above it, more of them with every release.
    await app.scrollTo(find.text(en.newsInstalled));
    expect(find.text(en.newsInstalled), findsOneWidget);
    await tester.pageBack();
    await app.settle();
    expect(find.byKey(const ValueKey('news-unread')), findsNothing);
    expect(await app.run(() => app.store.setting(newsSeenSetting)), '59');
    await app.close();
  });
}
