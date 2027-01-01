// Under the cover no ordinary screen leads to one that asks for the PIN,
// and behind the lock the safety page leads nowhere that shows history.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/about_screen.dart';
import 'package:notoryx_core/screens/alerts_screen.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/filters_screen.dart';
import 'package:notoryx_core/screens/home_tab.dart';
import 'package:notoryx_core/screens/pin_pad.dart';
import 'package:notoryx_core/screens/radio_settings_screen.dart';
import 'package:notoryx_core/screens/safety_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';

void main() {
  /// A screen tall enough that a list builds every row.
  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<ConnectedApp> open(
    WidgetTester tester,
    Widget Function(ConnectedApp app) home, {
    Future<void> Function(ConnectedApp app)? before,
  }) {
    tall(tester);
    return ConnectedApp.open(
      tester,
      home: home,
      before: before,
      overrides: [messageNotifierProvider.overrideWithValue(FakeNotifier())],
    );
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

  Future<void> raise(WidgetTester tester, ConnectedApp app) async {
    containerOf(tester).read(coverModeProvider.notifier).raise();
    await app.settle();
  }

  group('under the cover, rows that would ask for the PIN are left out', () {
    testWidgets('blocked senders, on Filters', (tester) async {
      final app = await open(tester, (_) => const FiltersScreen());
      final row = find.byKey(const ValueKey('filters-blocked'));
      expect(row, findsOneWidget);
      await raise(tester, app);
      expect(row, findsNothing);
      expect(find.byType(CoverGate), findsNothing);
      await app.close();
    });

    testWidgets('zone alerts, on Alerts', (tester) async {
      final app = await open(tester, (_) => const AlertsScreen());
      expect(find.text('Zone & trail alerts'), findsOneWidget);
      await raise(tester, app);
      expect(find.text('Zone & trail alerts'), findsNothing);
      await app.close();
    });

    testWidgets('the trip plan, on Home', (tester) async {
      final app = await open(
        tester,
        (app) => Scaffold(
          body: HomeTab(
            radioKey: app.radioKey,
            radioName: 'Base',
            onShowNodes: () {},
            onShowChats: () {},
          ),
        ),
      );
      expect(find.text('Trip plan'), findsOneWidget);
      await raise(tester, app);
      expect(find.text('Trip plan'), findsNothing);
      // The safety row beside it stays.
      expect(find.byKey(const ValueKey('home-safety')), findsOneWidget);
      await app.close();
    });

    testWidgets('identity key, backup and app lock, on Radio settings', (
      tester,
    ) async {
      final app = await open(tester, (_) => const RadioSettingsScreen());
      final key = find.byKey(const ValueKey('settings-identity-key'));
      expect(key, findsOneWidget);
      expect(find.text('Backup and restore'), findsOneWidget);
      expect(find.text('App lock'), findsOneWidget);
      await raise(tester, app);
      expect(key, findsNothing);
      expect(find.text('Backup and restore'), findsNothing);
      expect(find.text('App lock'), findsNothing);
      expect(find.byKey(const ValueKey('settings-filters')), findsOneWidget);
      await app.close();
    });

    testWidgets('backup and app lock, on Radio settings with no radio', (
      tester,
    ) async {
      final app = await open(tester, (_) => const RadioSettingsScreen());
      await app.setConnected(false);
      final lock = find.byKey(const ValueKey('offline-app-lock'));
      final backup = find.byKey(const ValueKey('offline-backup'));
      expect(lock, findsOneWidget);
      expect(backup, findsOneWidget);
      await raise(tester, app);
      expect(lock, findsNothing);
      expect(backup, findsNothing);
      expect(find.byKey(const ValueKey('offline-appearance')), findsOneWidget);
      await app.close();
    });

    testWidgets('backup, on About', (tester) async {
      final app = await open(tester, (_) => const AboutScreen());
      expect(find.text('Backup and restore'), findsOneWidget);
      await raise(tester, app);
      expect(find.text('Backup and restore'), findsNothing);
      await app.close();
    });

    testWidgets('the trip brief, on Safety', (tester) async {
      final app = await open(tester, (_) => const SafetyScreen());
      expect(find.text('Trip brief'), findsOneWidget);
      expect(find.text('Field Log'), findsOneWidget);
      await raise(tester, app);
      expect(find.text('Trip brief'), findsNothing);
      await app.close();
    });
  });

  testWidgets('behind the lock the safety page has no field log, reports or '
      'trip brief', (tester) async {
    final app = await open(
      tester,
      (_) => const SafetyScreen(),
      before: (app) => app.store.saveSetting(
        appLockSetting,
        '{"enabled":true,"seconds":60}',
      ),
    );
    expect(containerOf(tester).read(appLockProvider).locked, isTrue);
    expect(find.text('Field Log'), findsNothing);
    expect(find.text('Fill in a report and send it'), findsNothing);
    expect(find.text('Trip brief'), findsNothing);
    // SOS itself stays within reach.
    expect(find.byType(SafetyScreen), findsOneWidget);

    // Once it is unlocked they are back.
    await containerOf(tester).read(appLockProvider.notifier).apply();
    await app.settle();
    expect(containerOf(tester).read(appLockProvider).locked, isFalse);
    expect(find.text('Field Log'), findsOneWidget);
    expect(find.text('Fill in a report and send it'), findsNWidgets(2));
    expect(find.text('Trip brief'), findsOneWidget);
    await app.close();
  });

  group('a chat opened under the cover', () {
    final thread = Threads.channel(0);

    Future<ConnectedApp> openChat(
      WidgetTester tester, {
      required bool covered,
    }) async {
      final app = await open(
        tester,
        (_) => Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ConversationScreen(
                    thread: thread,
                    title: 'Public',
                    isChannel: true,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
        before: (app) => app.store.saveDraft(app.radioKey, thread, 'On my way'),
      );
      if (covered) await raise(tester, app);
      await tester.tap(find.text('open'));
      await app.settle();
      return app;
    }

    String box(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField).first).controller!.text;

    testWidgets('shows a stored draft as usual without the cover', (
      tester,
    ) async {
      final app = await openChat(tester, covered: false);
      expect(box(tester), 'On my way');
      await app.close();
    });

    testWidgets('shows no stored draft and writes none', (tester) async {
      final app = await openChat(tester, covered: true);
      expect(box(tester), isEmpty);
      await tester.enterText(find.byType(TextField).first, 'who is this');
      await tester.pump(const Duration(seconds: 1));
      await app.settle();
      expect(
        await tester.runAsync(() => app.store.draft(app.radioKey, thread)),
        'On my way',
      );
      await app.close();
    });
  });
}
