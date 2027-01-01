// The Alerts page, and the banner about a radio that stopped answering.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/mesh_alerts.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/main.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/alerts_screen.dart';
import 'package:notoryx_core/screens/safety_screen.dart';
import 'package:notoryx_core/screens/silent_link_banner.dart';
import 'package:notoryx_core/screens/telemetry_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';
import 'package:notoryx_core/screens/zone_alerts_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/open_connect.dart';
import '../support/scripted_radio.dart';

const _silence = 'How long the silence must last';
const _notAnswering =
    'The radio isn’t answering. If reconnecting doesn’t help, turn it off and '
    'on again.';

class _Connector implements RadioConnector {
  final links = <FakeRadioLink>[];

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => Stream.value(
    const BleTarget(deviceId: 'aa', label: 'MeshCore-Base', rssi: -60),
  );

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async {
    links.add(FakeRadioLink());
    ScriptedRadio(links.last);
    return links.last;
  }
}

/// Opened by the app without any radio.
class _NoRadio extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

/// Has the radio ignore everything for long enough to be noticed.
Future<void> _stopAnswering(WidgetTester tester, FakeRadioLink link) async {
  link.onSend = (_) => const [];
  for (var i = 0; i < 3; i++) {
    await tester.pump(RadioWatch.checkEvery);
    await tester.pump(const Duration(seconds: 6));
  }
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    bool Function()? allowed,
    Future<void> Function()? openSettings,
    MeshAlertSettings settings = const MeshAlertSettings(),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    textScale: textScale,
    before: (app) =>
        app.store.saveSetting(MeshAlertSettings.key, settings.encode()),
    home: (_) => ProviderScope(
      overrides: [
        notificationsAllowedProvider.overrideWith(
          (ref) async => allowed?.call() ?? true,
        ),
        notificationSettingsProvider.overrideWithValue(openSettings),
      ],
      child: const AlertsScreen(),
    ),
  );

  Finder choice(String alert) => find.descendant(
    of: find
        .ancestor(
          of: find.widgetWithText(SwitchListTile, alert),
          matching: find.byType(Column),
        )
        .first,
    matching: find.text(_silence),
  );

  testWidgets('switches and choices are kept', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await open(tester);
    expect(find.text(_silence), findsNothing);

    await app.tap(find.text('A favourite is back'));
    expect(choice('A favourite is back'), findsOneWidget);
    expect(find.text('6 hours'), findsOneWidget);
    await app.tap(choice('A favourite is back'));
    expect(find.text('1 hour'), findsOneWidget);
    expect(find.text('24 hours'), findsOneWidget);
    await app.tap(find.text('3 days'));

    await app.tap(find.text('A new node'));
    await app.tap(find.text('Your radio hears nothing'));
    await app.tap(choice('Your radio hears nothing'));
    await app.tap(find.text('30 minutes'));

    Future<MeshAlertSettings> saved() async => MeshAlertSettings.decode(
      await tester.runAsync<String?>(
        () => app.store.setting(MeshAlertSettings.key),
      ),
    );
    var s = await saved();
    expect([s.back, s.newNodes, s.quiet], everyElement(isTrue));
    expect(s.backAfter, const Duration(days: 3));
    expect(s.quietAfter, const Duration(minutes: 30));

    // Turned off, the choice is out of the way but not forgotten.
    await app.tap(find.text('A favourite is back'));
    expect(choice('A favourite is back'), findsNothing);
    s = await saved();
    expect(s.back, isFalse);
    expect(s.backAfter, const Duration(days: 3));
    await app.close();
  });

  testWidgets('says when the phone keeps notifications off', (tester) async {
    var allowed = false;
    var opened = 0;
    final app = await open(
      tester,
      allowed: () => allowed,
      openSettings: () async => opened++,
    );
    final note = find.textContaining('Notifications are off for this app');
    expect(note, findsOneWidget);
    await app.tap(find.text('Open notification settings'));
    expect(opened, 1);

    // Turned on in the phone's settings, and back.
    allowed = true;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.settle();
    expect(note, findsNothing);
    await app.close();
  });

  testWidgets('leads to the alerts set elsewhere', (tester) async {
    final app = await open(tester);
    for (final (row, page) in [
      ('Battery and sensor alerts', TelemetryScreen),
      ('Zone & trail alerts', ZoneAlertsScreen),
      ('SOS and check-ins', SafetyScreen),
    ]) {
      await app.scrollTo(find.text(row));
      await app.tap(find.text(row));
      expect(find.byType(page), findsOneWidget, reason: row);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await app.settle();
    }
    await app.close();
  });

  testWidgets('without any radio, only what needs none', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = MeshDatabase.inMemory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_NoRadio.new),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AlertsScreen(),
        ),
      ),
    );
    // The database needs real time, the screen needs frames.
    Future<void> settle(int rounds) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await settle(6);
    // Direct, channels, busy channels and the three mesh alerts.
    expect(find.byType(SwitchListTile), findsNWidgets(6));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump();
    expect(find.text('Zone & trail alerts'), findsOneWidget);
    expect(find.text('Battery and sensor alerts'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    // As ConnectedApp.close does. The busy channels switch was watching the
    // database, and closing it waits for that to end.
    await settle(4);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await open(
      tester,
      textScale: 2,
      allowed: () => false,
      settings: const MeshAlertSettings(
        back: true,
        quiet: true,
        newNodes: true,
      ),
    );
    expect(tester.takeException(), isNull);
    await app.scrollTo(find.text('A favourite is back'));
    await app.tap(choice('A favourite is back'));
    expect(find.text('24 hours'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await app.tap(find.text('24 hours'));
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }
    expect(find.text('SOS and check-ins').hitTestable(), findsOneWidget);
    await app.close();
  });

  test('the tools page has it, and finds it by what it is about', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final entry = allTools.singleWhere((t) => t.id == 'alerts');
    expect(entry.page(), isA<AlertsScreen>());
    expect(entry.matches(en, 'alerts'), isTrue);
    expect(entry.matches(en, 'favourites'), isTrue);
  });

  testWidgets('the banner fits a narrow phone with large text', (tester) async {
    // In front, it needs no notification.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      textScale: 2,
      home: (_) => const Scaffold(
        body: SafeArea(child: Column(children: [SilentLinkBanner()])),
      ),
    );
    expect(find.byType(MaterialBanner), findsNothing);
    await _stopAnswering(tester, app.radio.link);
    expect(find.text(_notAnswering), findsOneWidget);
    final button = tester.getSize(find.widgetWithText(TextButton, 'Reconnect'));
    expect(button.height, greaterThanOrEqualTo(44));
    expect(tester.takeException(), isNull);

    // Any sign of life takes it away.
    app.radio.link.emit([PushCode.messagesWaiting]);
    await app.settle();
    expect(find.byType(MaterialBanner), findsNothing);
    await app.close();
  });

  testWidgets('from the home page, a stuck radio is connected again', (
    tester,
  ) async {
    final db = MeshDatabase.inMemory();
    final connector = _Connector();
    final notifier = FakeNotifier();
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(connector),
          reconnectDelaysProvider.overrideWithValue(const [
            Duration(milliseconds: 100),
          ]),
          messageNotifierProvider.overrideWithValue(notifier),
          foregroundCheckProvider.overrideWithValue(() => true),
          deepLinkProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: const NotoryxApp(),
      ),
    );
    await settle();
    await openConnect(tester);
    await tester.tap(find.text('MeshCore-Base'));
    await settle();
    expect(find.byType(MaterialBanner), findsNothing);

    await _stopAnswering(tester, connector.links.single);
    expect(find.text(_notAnswering), findsOneWidget);
    expect(notifier.shown, isEmpty);

    await tester.tap(find.text('Reconnect'));
    await tester.pump();
    expect(find.text(_notAnswering), findsNothing);
    await settle();
    expect(connector.links, hasLength(2));
    expect(find.text('Base'), findsWidgets);
    await tester.pump(const Duration(minutes: 10));
    await settle();
    expect(connector.links, hasLength(2));
    expect(find.text(_notAnswering), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await settle();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });
}
