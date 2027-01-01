import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/wifi_radios.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart' show RadioLink;
import 'package:notoryx_core/screens/connect_screen.dart';
import 'package:notoryx_core/screens/setup_guide_screen.dart';
import 'package:notoryx_core/screens/troubleshooting_screen.dart';
import 'package:notoryx_core/screens/wifi_connect_section.dart';

import '../support/connected_app.dart';
import '../support/mdns_answers.dart';

class _Radios implements RadioConnector {
  int scans = 0;
  Stream<BleTarget> found = const Stream.empty();

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) {
    scans++;
    return found;
  }

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) => throw UnimplementedError();
}

void main() {
  Finder byKey(String key) => find.byKey(ValueKey(key));

  testWidgets('shows the radio in use and leaves it alone', (tester) async {
    final radios = _Radios();
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const ConnectScreen(),
      overrides: [radioConnectorProvider.overrideWithValue(radios)],
    );
    expect(find.text('Connection'), findsOneWidget);
    expect(byKey('connection-card'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(byKey('connection-disconnect'), findsOneWidget);
    // Looking for others could disturb the link in use.
    expect(radios.scans, 0);
    expect(app.sync.radio, isNotNull);
    await app.close();
  });

  Future<void> save(ConnectedApp app) => app.store.saveSetting(
    ConnectionController.lastRadioSetting,
    jsonEncode({
      'target': const TcpTarget(host: '10.0.0.2').toJson(),
      'radioKey': 'ab' * 32,
      'radioName': 'Ridge Relay',
      'autoConnect': false,
    }),
  );

  testWidgets('the card ends the search before it connects', (tester) async {
    var ended = 0;
    final radios = _Radios();
    final search = StreamController<BleTarget>(onCancel: () => ended++);
    radios.found = search.stream;
    final app = await ConnectedApp.open(
      tester,
      // Opened with no radio in use, so it searches.
      home: (_) => Consumer(
        builder: (_, ref, _) => ref.watch(connectionProvider) is Connected
            ? const SizedBox()
            : const ConnectScreen(),
      ),
      before: save,
      overrides: [radioConnectorProvider.overrideWithValue(radios)],
    );
    await app.setConnected(false);
    expect(radios.scans, 1);
    expect(ended, 0);
    await app.tap(byKey('connection-reconnect'));
    expect(ended, 1);
    await app.close();
  });

  testWidgets('a radio that would not connect leads to the checks', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const ConnectScreen(),
      before: save,
      overrides: [radioConnectorProvider.overrideWithValue(_Radios())],
    );
    await app.setConnected(false);
    expect(byKey('connection-trouble'), findsNothing);
    ProviderScope.containerOf(tester.element(find.byType(ConnectScreen)))
        .read(connectionProvider.notifier)
        .viewSaved(
          radioKey: 'ab' * 32,
          radioName: 'Ridge Relay',
          error: 'The radio did not answer.',
        );
    await app.settle();
    await app.tap(byKey('connection-trouble'));
    await app.settle();
    expect(find.byType(TroubleScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('shows no saved radio under the cover', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const ConnectScreen(),
      before: save,
      overrides: [
        radioConnectorProvider.overrideWithValue(_Radios()),
        savedRadiosProvider.overrideWith(
          (ref) => Stream.value([
            Radio(
              publicKey: 'cd' * 32,
              name: 'Hut Base',
              lastConnectedAt: 1,
              contactsSince: 0,
            ),
          ]),
        ),
      ],
    );
    await app.setConnected(false);
    expect(find.text('Ridge Relay'), findsOneWidget);
    expect(find.textContaining('10.0.0.2'), findsOneWidget);
    expect(find.textContaining('Hut Base'), findsOneWidget);
    ProviderScope.containerOf(tester.element(find.byType(ConnectScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(find.text('Ridge Relay'), findsNothing);
    expect(find.textContaining('10.0.0.2'), findsNothing);
    expect(byKey('connection-card'), findsNothing);
    // Nor the names of radios with chats on this phone.
    expect(find.textContaining('Hut Base'), findsNothing);
    await app.close();
  });

  testWidgets('asks before switching to another radio', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const ConnectScreen(),
      overrides: [radioConnectorProvider.overrideWithValue(_Radios())],
    );
    await app.scrollTo(byKey('connect-way-wifi'));
    await app.tap(byKey('connect-way-wifi'));
    await app.scrollTo(byKey('wifi-connect'));
    await tester.enterText(byKey('wifi-address'), '10.0.0.2');
    await app.tap(byKey('wifi-connect'));
    expect(byKey('connection-switch-yes'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    final context = tester.element(find.byType(ConnectScreen));
    expect(
      ProviderScope.containerOf(context).read(connectionProvider),
      isA<Connected>(),
    );
    await app.close();
  });

  testWidgets('forgets a saved radio only after asking', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const ConnectScreen(),
      before: (app) => app.store.saveSetting(
        ConnectionController.lastRadioSetting,
        jsonEncode({
          'target': const TcpTarget(host: '10.0.0.2').toJson(),
          'radioKey': 'ab' * 32,
          'radioName': 'Ridge Relay',
          'autoConnect': false,
        }),
      ),
      overrides: [radioConnectorProvider.overrideWithValue(_Radios())],
    );
    Future<String?> saved() =>
        app.run(() => app.store.setting(ConnectionController.lastRadioSetting));
    await app.setConnected(false);
    expect(find.text('Not connected'), findsOneWidget);
    await app.tap(byKey('connection-forget'));
    await app.tap(find.text('Cancel'));
    expect(await saved(), isNotNull);
    await app.tap(byKey('connection-forget'));
    await app.tap(byKey('connection-forget-yes'));
    expect(await saved(), isNull);
    expect(byKey('connection-card'), findsNothing);
    await app.close();
  });

  testWidgets('Wi-Fi: finds, says nothing found, and checks an address', (
    tester,
  ) async {
    final picked = <TcpTarget>[];
    var socket = FakeMdnsSocket();
    final app = await ConnectedApp.open(
      tester,
      home: (_) => Scaffold(
        body: ListView(
          children: [WifiConnectSection(enabled: true, onConnect: picked.add)],
        ),
      ),
      overrides: [
        wifiSearchSupportedProvider.overrideWithValue(true),
        mdnsSocketProvider.overrideWithValue(() async => socket),
      ],
    );
    expect(
      find.textContaining('no password and no encryption'),
      findsOneWidget,
    );
    await app.tap(byKey('wifi-search'));
    await tester.pump(wifiSearchTime);
    await tester.pump();
    expect(find.text('No radios found on this network'), findsOneWidget);

    socket = FakeMdnsSocket();
    await app.tap(byKey('wifi-search'));
    socket.say(radioAnnouncement('abc', node: 'Ridge Relay'));
    await app.settle();
    await app.tap(find.text('Ridge Relay'));
    expect(picked.single.host, '192.168.1.50');
    expect(socket.closed, isTrue);

    await tester.enterText(byKey('wifi-address'), 'radio:99999');
    await app.tap(byKey('wifi-connect'));
    expect(find.textContaining('from 1 to 65535'), findsOneWidget);
    expect(picked, hasLength(1));
    await tester.enterText(byKey('wifi-address'), 'radio.local:81');
    await app.tap(byKey('wifi-connect'));
    expect(picked.last.port, 81);
    await app.close();
  });

  testWidgets('Wi-Fi: where searching cannot work, typing is offered', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => Scaffold(
        body: ListView(
          children: [WifiConnectSection(enabled: true, onConnect: (_) {})],
        ),
      ),
      overrides: [wifiSearchSupportedProvider.overrideWithValue(false)],
    );
    expect(byKey('wifi-search'), findsNothing);
    expect(byKey('wifi-address'), findsOneWidget);
    expect(find.textContaining('can’t search the network'), findsOneWidget);
    await app.close();
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('setup guide fits with large text in $locale', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await ConnectedApp.open(
        tester,
        locale: locale,
        textScale: 2,
        home: (_) => const SetupGuideScreen(),
        overrides: [radioConnectorProvider.overrideWithValue(_Radios())],
      );
      expect(byKey('setup-connected'), findsOneWidget);
      await app.scrollTo(byKey('setup-later'));
      expect(tester.takeException(), isNull);
      await app.close();
    });
  }

  testWidgets('setup guide opens the connection page and greys out USB', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const SetupGuideScreen(),
      overrides: [radioConnectorProvider.overrideWithValue(_Radios())],
    );
    await app.scrollTo(byKey('setup-usb'));
    expect(find.text('Not possible on this device.'), findsOneWidget);
    await app.scrollTo(byKey('setup-wifi'));
    await app.tap(byKey('setup-wifi'));
    expect(find.byType(ConnectScreen), findsOneWidget);
    await app.close();
  });
}
