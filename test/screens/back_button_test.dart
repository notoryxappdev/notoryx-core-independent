import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/demo.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/app_lock_screen.dart';
import 'package:notoryx_core/screens/demo_layer.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/page_ground.dart';
import 'package:notoryx_core/screens/safety_screen.dart';
import 'package:notoryx_core/widgets/back_closes.dart';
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

  /// A Back swipe as Android 16 sends it, or the button before that.
  Future<void> back(WidgetTester tester, {required bool swipe}) async {
    if (!swipe) {
      await tester.binding.handlePopRoute();
      return;
    }
    Future<void> send(String method, [Object? event]) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, event),
          ),
          (_) {},
        );
    Map<String, Object> at(double x, double progress) => {
      'touchOffset': [x, 300.0],
      'progress': progress,
      'swipeEdge': 0,
    };
    await send('startBackGesture', at(5, 0));
    await tester.pump();
    await send('updateBackGestureProgress', at(200, 0.6));
    await tester.pump();
    await send('commitBackGesture');
  }

  for (final swipe in [false, true]) {
    final by = swipe ? 'a swipe' : 'the button';

    testWidgets('Back by $by on the lock leaves the pages under it alone', (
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
              // As in the app, where the theme has a say in the swipe.
              theme: grounded(ThemeData()),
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

      await back(tester, swipe: swipe);
      await settle();
      expect(find.text('under'), findsOneWidget);
      expect(find.text('NOTORYX Independent is locked'), findsOneWidget);
      expect((away, closed), (0, 1));

      // Safety on top of the lock closes first.
      await tester.tap(find.byIcon(Icons.health_and_safety_outlined));
      await settle();
      expect(find.byType(SafetyScreen), findsOneWidget);
      await back(tester, swipe: swipe);
      await settle();
      expect(find.byType(SafetyScreen), findsNothing);
      expect((away, closed), (0, 1));

      held = true;
      ProviderScope.containerOf(tester.element(find.byType(AppLockGate)))
          .invalidate(holdsRadioProvider);
      await back(tester, swipe: swipe);
      await settle();
      expect((away, closed), (1, 1));
      expect(find.text('NOTORYX Independent is locked'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await settle();
      await tester.runAsync(
        () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
      );
    });

    testWidgets('Back by $by in the demo leaves what is under it alone', (
      tester,
    ) async {
      final db = MeshDatabase.inMemory();
      Future<void> settle([int rounds = 12]) async {
        for (var i = 0; i < rounds; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      var searchClosed = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            connectionProvider.overrideWith(_Idle.new),
            deepLinkProvider.overrideWith((_) => const Stream.empty()),
          ],
          child: LockBackGuard(
            child: MaterialApp(
              theme: grounded(ThemeData()),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (_, child) =>
                  AppLockGate(child: DemoLayer(child: child!)),
              initialRoute: '/under',
              routes: {
                '/': (_) => const Text('first'),
                '/under': (_) => Scaffold(
                  body: BackCloses(
                    onBack: () => searchClosed++,
                    child: const Text('under'),
                  ),
                ),
              },
            ),
          ),
        ),
      );
      await settle();
      final outside = ProviderScope.containerOf(
        tester.element(find.byType(DemoLayer)),
      );
      outside.read(demoProvider.notifier).start().ignore();
      await settle(25);
      expect(find.byType(CoreNavBar), findsOneWidget);

      // A page of the demo, then a tab of it, close with one Back each.
      demoNavigator.currentState!
          .push(MaterialPageRoute<void>(builder: (_) => const Text('on top')))
          .ignore();
      await settle();
      expect(find.text('on top'), findsOneWidget);
      await back(tester, swipe: swipe);
      await settle();
      expect(find.text('on top'), findsNothing);
      await tester.tap(tab('Chats'));
      await settle();
      expect(selected(tester), 1);
      await back(tester, swipe: swipe);
      await settle();
      expect(selected(tester), 0);
      expect((searchClosed, closed), (0, 0));

      // Afterwards it is all as it was, and Back is the app's again.
      outside.read(demoProvider.notifier).stop();
      await settle();
      expect(find.text('under'), findsOneWidget);
      await back(tester, swipe: swipe);
      await settle();
      expect((searchClosed, closed), (1, 0));
      expect(find.text('under'), findsOneWidget);
      await back(tester, swipe: swipe);
      await settle();
      expect(find.text('first'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await settle(4);
      await tester.runAsync(
        () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
      );
      await tester.pump(const Duration(seconds: 1));
    });
  }
}

class _Idle extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}
