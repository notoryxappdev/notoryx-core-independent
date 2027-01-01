import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/app_lock_screen.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/safety_screen.dart';
import 'package:notoryx_core/widgets/core_nav_bar.dart';

import '../support/connected_app.dart';
import '../support/tabs.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  /// How often the app asked Android to close it.
  late int closed;

  setUp(() {
    closed = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.pop') closed++;
          return null;
        });
  });

  int selected(WidgetTester tester) =>
      tester.widget<CoreNavBar>(find.byType(CoreNavBar)).selected;

  testWidgets('Back leads Home, and from there keeps the radio', (
    tester,
  ) async {
    var away = 0;
    final app = await ConnectedApp.open(
      tester,
      home: (app) => HomeScreen(radioKey: app.radioKey, radioName: 'Base'),
      overrides: [
        toBackgroundProvider.overrideWithValue(() async => away++),
        deepLinkProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
    for (final label in ['Chats', 'Nodes', 'More']) {
      await app.tap(tab(label));
      expect(selected(tester), isNot(0));
      await tester.binding.handlePopRoute();
      await app.settle();
      expect(selected(tester), 0, reason: label);
    }
    expect((away, closed), (0, 0));

    await tester.binding.handlePopRoute();
    await app.settle();
    expect((away, closed), (1, 0));

    // The same under the cover, where nothing may look different.
    ProviderScope.containerOf(tester.element(find.byType(HomeScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    await tester.binding.handlePopRoute();
    expect((away, closed), (2, 0));

    // With no radio there is no link to lose: the app closes as before.
    await app.setConnected(false);
    await tester.binding.handlePopRoute();
    expect((away, closed), (2, 1));
    await app.close();
  });

  testWidgets('Back first closes what a tab has open', (tester) async {
    var away = 0;
    final app = await ConnectedApp.open(
      tester,
      home: (app) => HomeScreen(radioKey: app.radioKey, radioName: 'Base'),
      overrides: [
        toBackgroundProvider.overrideWithValue(() async => away++),
        deepLinkProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
    var open = 0;
    void add() {
      open++;
      ModalRoute.of(tester.element(find.byType(CoreNavBar)))!
          .addLocalHistoryEntry(LocalHistoryEntry(onRemove: () => open--));
    }

    // With a radio, on another tab and on Home.
    await app.tap(tab('Chats'));
    add();
    add();
    for (final left in [1, 0]) {
      await tester.binding.handlePopRoute();
      await app.settle();
      expect((open, selected(tester)), (left, 1));
    }
    await tester.binding.handlePopRoute();
    await app.settle();
    expect(selected(tester), 0);
    add();
    await tester.binding.handlePopRoute();
    await app.settle();
    expect((open, away, closed), (0, 0, 0));
    await tester.binding.handlePopRoute();
    expect(away, 1);

    // Without one, where Back closes the app in the end.
    await app.setConnected(false);
    add();
    await tester.binding.handlePopRoute();
    await app.settle();
    expect((open, closed), (0, 0));
    await tester.binding.handlePopRoute();
    expect((away, closed), (1, 1));
    await app.close();
  });

  testWidgets('Back on the lock leaves the pages under it alone', (
    tester,
  ) async {
    final db = MeshDatabase.inMemory();
    await tester.runAsync(
      () =>
          MeshStore(db)
              .saveSetting(appLockSetting, '{"enabled":true,"seconds":0}'),
    );
    var away = 0;
    var held = false;
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          appAuthenticatorProvider.overrideWithValue(
            () async => AuthResult.failed,
          ),
          toBackgroundProvider.overrideWithValue(() async => away++),
          holdsRadioProvider.overrideWith((_) => held),
        ],
        child: LockBackGuard(
          child: MaterialApp(
            builder: (_, child) => AppLockGate(child: child!),
            initialRoute: '/under',
            routes: {
              '/': (_) => const Text('first'),
              '/under': (_) => const Scaffold(body: Text('under')),
            },
          ),
        ),
      ),
    );
    await settle();
    expect(find.text('NOTORYX Independent is locked'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await settle();
    expect(find.text('under'), findsOneWidget);
    expect(find.text('NOTORYX Independent is locked'), findsOneWidget);
    expect((away, closed), (0, 1));

    // Safety on top of the lock closes first.
    await tester.tap(find.byIcon(Icons.health_and_safety_outlined));
    await settle();
    expect(find.byType(SafetyScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.byType(SafetyScreen), findsNothing);
    expect((away, closed), (0, 1));

    held = true;
    ProviderScope.containerOf(tester.element(find.byType(AppLockGate)))
        .invalidate(holdsRadioProvider);
    await tester.binding.handlePopRoute();
    await settle();
    expect((away, closed), (1, 1));
    expect(find.text('NOTORYX Independent is locked'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
  });
}
