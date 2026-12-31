import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/coverage_sharing.dart';
import 'package:notoryx_core/app/demo.dart';
import 'package:notoryx_core/app/network_stats_sharing.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/tak_feed.dart';
import 'package:notoryx_core/app/app_background.dart';
import 'package:notoryx_core/app/backup_service.dart';
import 'package:notoryx_core/app/db_encryption_control.dart';
import 'package:notoryx_core/app/gifs.dart';
import 'package:notoryx_core/app/hop_names.dart';
import 'package:notoryx_core/app/map_download.dart';
import 'package:notoryx_core/app/map_packs.dart';
import 'package:notoryx_core/app/observer_reach.dart';
import 'package:notoryx_core/app/places_io.dart';
import 'package:notoryx_core/app/trail_store.dart';
import 'package:notoryx_core/app/track_log.dart';
import 'package:notoryx_core/app/translate.dart';
import 'package:notoryx_core/app/trip.dart';
import 'package:notoryx_core/app/wifi_radios.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/demo/demo_mesh.dart';
import 'package:notoryx_core/demo/demo_radio_link.dart';
import 'package:notoryx_core/radio/radio.dart';

/// Every command the app knows, with enough bytes behind it to be read.
Map<int, List<int>> _commands(Uint8List repeater) => {
  for (final code in [
    CommandCode.appStart,
    CommandCode.getContacts,
    CommandCode.getDeviceTime,
    CommandCode.setDeviceTime,
    CommandCode.sendSelfAdvert,
    CommandCode.syncNextMessage,
    CommandCode.getBatteryAndStorage,
    CommandCode.deviceQuery,
    CommandCode.getAutoAddConfig,
    CommandCode.getCustomSettings,
    CommandCode.getRepeatFrequencies,
    CommandCode.exportPrivateKey,
    CommandCode.exportContact,
    CommandCode.signStart,
    CommandCode.signFinish,
    CommandCode.setFloodScope,
    CommandCode.getAreaRegion,
    CommandCode.planAreaRoute,
    CommandCode.setAreaRegion,
    CommandCode.sendChannelTextInArea,
    CommandCode.sendChannelData,
    CommandCode.sendRawPacket,
    CommandCode.signData,
  ])
    code: const [0, 0, 0, 0],
  for (final code in [
    CommandCode.sendLogin,
    CommandCode.sendStatusRequest,
    CommandCode.hasConnection,
    CommandCode.logout,
    CommandCode.resetPath,
    CommandCode.shareContact,
    CommandCode.exportContact,
  ])
    code: repeater,
  CommandCode.getChannel: const [0],
  CommandCode.getStats: const [StatsGroup.core],
  CommandCode.sendTelemetryRequest: const [0, 0, 0],
  CommandCode.setTxPower: const [20],
  CommandCode.setAdvertName: utf8.encode('Sam'),
  CommandCode.runCliCommand: utf8.encode('get buzzer'),
  CommandCode.setPathHashMode: const [0, 1],
  CommandCode.sendTextMessage: [
    0, 0, 1, 0, 0, 0, //
    ...repeater.sublist(0, 6),
    ...utf8.encode('hi'),
  ],
  CommandCode.sendChannelText: [0, 0, 1, 0, 0, 0, ...utf8.encode('hi')],
};

Future<void> _wait(bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('the demo radio', () {
    test('answers every command, and says no to what it cannot do', () async {
      final link = DemoRadioLink();
      final heard = <int>[];
      link.frames.listen((f) => heard.add(f[0]));
      final repeater = demoNodes()
          .firstWhere((n) => n.type == NodeType.repeater)
          .publicKey;
      for (final MapEntry(:key, :value) in _commands(repeater).entries) {
        heard.clear();
        await link.send(Uint8List.fromList([key, ...value]));
        await Future<void>.delayed(Duration.zero);
        expect(heard, isNotEmpty, reason: 'command $key');
      }
      await link.close();
    });

    test('survives commands cut short or full of nonsense', () async {
      final link = DemoRadioLink();
      var answers = 0;
      link.frames.listen((_) => answers++);
      for (var code = 0; code < 256; code++) {
        if (code == CommandCode.reboot) continue;
        for (final length in [0, 1, 5, 40, 120]) {
          await link.send(
            Uint8List.fromList([code, for (var i = 0; i < length; i++) 0xFF]),
          );
          await Future<void>.delayed(Duration.zero);
        }
      }
      expect(answers, greaterThan(256));
      await link.close();
    });

    test('has nodes that can be told apart, with real adverts', () {
      final nodes = demoNodes();
      expect({for (final n in nodes) n.publicKey.first}.length, nodes.length);
      for (final n in nodes) {
        final packet = demoAdvert(
          key: n.privateKey,
          name: n.name,
          type: n.type,
          at: 1700000000,
          latitude: n.latitude,
          longitude: n.longitude,
        );
        final payload = Uint8List.sublistView(packet, 2);
        expect(advertSignatureValid(payload), isTrue, reason: n.name);
        expect(parseAdvertPayload(payload)?.name, n.name);
      }
    });

    test('stops when it is closed', () async {
      final link = DemoRadioLink();
      await link.close();
      await link.done;
      expect(
        () => link.send(Uint8List.fromList([CommandCode.appStart])),
        throwsA(isA<LinkClosedException>()),
      );
    });
  });

  group('the demo', () {
    late MeshDatabase db;
    late MeshStore store;
    late ProviderContainer app;

    setUp(() async {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      await store.saveSetting(themeSetting, 'dark');
      await store.saveSetting('mqtt_secret_thing', 'mine');
      app = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(const DemoConnector()),
          demoScreensGoneProvider.overrideWithValue(() async {}),
        ],
      );
      app.listen(demoProvider, (_, _) {});
    });
    tearDown(() async {
      app.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await db.close();
    });

    Future<ProviderContainer> start() async {
      await app.read(demoProvider.notifier).start();
      final demo = app.read(demoProvider)!.container;
      demo.listen(connectionProvider, (_, _) {});
      await _wait(() => demo.read(connectionProvider) is Connected);
      return demo;
    }

    test('connects with nodes and messages of its own', () async {
      final demo = await start();
      final key = (demo.read(connectionProvider) as Connected).radio.key;
      final inside = demo.read(storeProvider);
      final contacts = await inside.watchContacts(key).first;
      expect(contacts, hasLength(demoNodes().length));
      expect(demo.read(demoModeProvider), isTrue);
      expect(demo.read(demoOfferedProvider), isFalse);

      // Nothing of it is in the real store.
      expect(await store.watchContacts(key).first, isEmpty);
      expect(await store.watchRadios().first, isEmpty);
      expect(
        await store.setting(ConnectionController.lastRadioSetting),
        isNull,
      );
      expect(app.read(connectionProvider), isNot(isA<Connected>()));
    });

    test('takes over how things look, and nothing else', () async {
      final demo = await start();
      final inside = demo.read(storeProvider);
      expect(await inside.setting(themeSetting), 'dark');
      expect(await inside.setting('mqtt_secret_thing'), isNull);
      await inside.saveSetting(themeSetting, 'light');
      expect(await store.setting(themeSetting), 'dark');
    });

    test('sends no call for help and reaches nothing outside', () async {
      final demo = await start();
      final safety = demo.read(safetyProvider.notifier);
      await demo.read(safetyProvider.future);
      for (final call in <Future<void> Function()>[
        safety.sendSos,
        safety.checkIn,
        () => safety.startTimer(const Duration(minutes: 30)),
        () => safety.resendCheckIn({'x'}),
        () => safety.sendTripBrief('x'),
      ]) {
        await expectLater(call(), throwsA(isA<SafetyException>()));
      }
      final reply = await demo.read(coveragePostProvider)(
        Uri.parse('https://example.org'),
        '',
        const {},
      );
      expect(reply.status, 503);
      await expectLater(demo.read(takSocketProvider)(0), throwsStateError);
      expect(
        () => demo
            .read(radioConnectorProvider)
            .open(const TcpTarget(host: '10.0.0.2')),
        throwsA(isA<LinkClosedException>()),
      );
      expect(demo.read(networkStatsPostProvider), isNotNull);
    });

    test('hands out no real folder, file, key or web client', () async {
      final demo = await start();
      Future<void> refused(Future<Object?> Function() ask) =>
          expectLater(ask(), throwsA(isA<NotInDemo>()));
      // Kept alive while asked, as a page would.
      for (final folder in [
        mapPackDirProvider,
        mapAreaDirProvider,
        trailDirProvider,
        backupTempProvider,
      ]) {
        final sub = demo.listen(folder, (_, _) {});
        await refused(() => demo.read(folder.future));
        sub.close();
      }
      await refused(() => demo.read(backgroundDirProvider)());
      await refused(() => demo.read(mdnsSocketProvider)());
      expect(await demo.read(dbKeyStoreProvider).read(), isNull);
      await refused(() => demo.read(dbKeyStoreProvider).write('x'));
      await refused(() => demo.read(dbKeyStoreProvider).delete());
      expect(demo.read(translatorProvider), isNull);

      expect(await demo.read(trackFileSaverProvider)('x', Uint8List(1)), false);
      expect(await demo.read(placesFilePickerProvider)(), isNull);
      // Said each time, so that the button doesn't look broken.
      expect(demo.read(demoRefusalsProvider), 2);
    });

    test('changes neither the database file nor any backup', () async {
      final demo = await start();
      Future<void> refused(Future<Object?> Function() ask) =>
          expectLater(ask(), throwsA(isA<NotInDemo>()));
      final encryption = demo.read(dbEncryptionProvider.notifier);
      await refused(() => encryption.set(true));
      await refused(() => encryption.set(false));
      expect(
        await demo.read(dbEncryptionDefaultProvider.future),
        EncryptionDefault.notHere,
      );
      final backups = demo.read(backupServiceProvider);
      await refused(() => backups.backUp('password'));
      await refused(backups.pick);
      await refused(() => backups.importFromCore(Uint8List(1), 'password'));
      await refused(
        () => backups.restore((
          info: (schemaVersion: 1, appVersion: '1', exportedAt: DateTime(2026)),
          sqlite: Uint8List(1),
        )),
      );
    });

    test('loads no GIF, repeater name or reach', () async {
      final demo = await start();
      var asked = 0;
      final names = HopNamesNotifier.fetch, reach = ReachNotifier.fetch;
      HopNamesNotifier.fetch = (_) async => asked++;
      ReachNotifier.fetch = (_) async => (status: 200, body: asked++);
      addTearDown(() {
        HopNamesNotifier.fetch = names;
        ReachNotifier.fetch = reach;
      });
      await HttpOverrides.runZoned(
        () async {
          final sub = demo.listen(gifProvider('abc123DEF'), (_, _) {});
          expect(await demo.read(gifProvider('abc123DEF').future), isNull);
          sub.close();
        },
        createHttpClient: (_) {
          asked++;
          throw const SocketException('no internet in tests');
        },
      );
      await demo.read(hopNamesProvider.notifier).setOnline(true);
      demo.read(hopNamesProvider.notifier).want(['aabbcc']);
      await demo.read(observerReachProvider.notifier).setOn(true);
      expect(
        await demo.read(observerReachProvider.notifier).check('ab' * 32),
        isA<ReachFailed>(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(asked, 0);
    });

    test('starts no trip', () async {
      final demo = await start();
      final key = (demo.read(connectionProvider) as Connected).radio.key;
      final trip = demo.read(tripControllerProvider(key));
      await expectLater(trip.start(), throwsA(isA<SafetyException>()));
      final trips = demo.read(tripStoreProvider(key));
      expect((await trips.plan()).started, isFalse);
      expect(await trips.log(), isEmpty);
    });

    test('is gone when left, and starts afresh', () async {
      final first = await start();
      await first.read(storeProvider).saveSetting('x', 'y');
      app.read(demoProvider.notifier)
        ..stop()
        ..stop();
      expect(app.read(demoProvider), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final second = await start();
      expect(second, isNot(same(first)));
      expect(await second.read(storeProvider).setting('x'), isNull);
    });

    test('ends when the cover goes up', () async {
      final covered = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          demoScreensGoneProvider.overrideWithValue(() async {}),
        ],
      );
      covered.listen(demoProvider, (_, _) {});
      await covered.read(demoProvider.notifier).start();
      expect(covered.read(demoProvider), isNotNull);
      covered.read(coverModeProvider.notifier).raise();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(covered.read(demoProvider), isNull);
      await covered.read(demoProvider.notifier).start();
      expect(covered.read(demoProvider), isNull);
      covered.dispose();
    });
  });
}
