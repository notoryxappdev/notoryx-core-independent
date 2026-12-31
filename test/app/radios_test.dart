import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/app/mesh_alerts.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/safety_radios.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_notifier.dart';
import '../support/several_radios.dart';

class _Updating extends UpdatingFirmware {
  @override
  bool build() => true;
}

class _Keeper implements BackgroundKeeper {
  final calls = <String>[];

  @override
  Future<void> start(String text) async => calls.add(text);

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<bool> batteryUnrestricted() async => true;

  @override
  Future<void> requestBatteryUnrestricted() async {}
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MeshStore store;
  late RadioOnTheShelf camp, ridge, lake;
  late ShelfConnector connector;
  late FakeNotifier notifier;
  late _Keeper keeper;
  late ProviderContainer app;

  /// Starts the app, as main.dart does.
  ProviderContainer launch({bool updating = false}) {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        radioConnectorProvider.overrideWithValue(connector),
        messageNotifierProvider.overrideWithValue(notifier),
        foregroundCheckProvider.overrideWithValue(() => false),
        keepAliveProvider.overrideWithValue(keeper),
        phonePositionProvider.overrideWithValue(
          () async => const LatLng(35, -83),
        ),
        reconnectDelaysProvider.overrideWithValue(const [
          Duration(milliseconds: 20),
        ]),
        otherRadioDelaysProvider.overrideWithValue(const [
          Duration(milliseconds: 20),
        ]),
        radioStaggerProvider.overrideWithValue(
          const Duration(milliseconds: 10),
        ),
        takeOverDelaysProvider.overrideWithValue((
          usual: const Duration(milliseconds: 30),
          failed: const Duration(milliseconds: 60),
          choosing: const Duration(milliseconds: 400),
        )),
        outboxGapProvider.overrideWithValue(Duration.zero),
        if (updating) updatingFirmwareProvider.overrideWith(_Updating.new),
      ],
    );
    for (final runner in [
      messageAlertsProvider,
      keepAliveWatcherProvider,
      radiosProvider,
      sosWatchdogProvider,
      safetyAgainProvider,
      outboxSenderProvider,
    ]) {
      container.listen(runner, (_, _) {});
    }
    return container;
  }

  RadiosController radios() => app.read(radiosProvider);
  List<OtherRadio> others() => app.read(otherRadiosProvider);
  RadioConnectionState inUse() => app.read(connectionProvider);
  String? keyInUse() => app.read(radioKeyProvider);

  /// Waits until [done], five seconds at most.
  Future<void> until(bool Function() done, [String? what]) async {
    for (var i = 0; i < 1000; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('never happened: ${what ?? 'what was waited for'}');
  }

  Future<void> rest([int ms = 60]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> connectCamp() async {
    await app.read(connectionProvider.notifier).connect(ble('camp'));
    await until(() => inUse() is Connected, 'camp in use');
    await rest(10); // what follows the connection has seen it
  }

  Future<OtherRadio> add(String address, RadioOnTheShelf radio) async {
    expect(radios().add(ble(address)), isNull);
    await until(
      () => others().any((r) => r.connected && r.radioKey == radio.hexKey),
      '$address beside it',
    );
    return others().firstWhere((r) => r.radioKey == radio.hexKey);
  }

  Future<List<String>> chat(RadioOnTheShelf radio, String thread) async => [
    for (final m in await store.watchThread(radio.hexKey, thread).first) m.body,
  ];

  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    camp = RadioOnTheShelf('Camp', 0x21);
    // The same channel as #trail, in another place, and one of its own.
    ridge = RadioOnTheShelf(
      'Ridge Relay',
      0x22,
      channels: const {0: ('Public', 0x8b), 2: ('Trail', 0x11)},
    );
    lake = RadioOnTheShelf(
      'Lake',
      0x23,
      channels: const {0: ('Fishing', 0x77)},
    );
    connector = ShelfConnector({'camp': camp, 'ridge': ridge, 'lake': lake});
    notifier = FakeNotifier();
    keeper = _Keeper();
    app = launch();
  });

  tearDown(() async {
    app.dispose();
    await rest(20);
    await db.close();
  });

  group('With one radio', () {
    test('nothing is different', () async {
      await connectCamp();
      camp.hearsPost('Sam: hello');
      await until(() => notifier.shown.isNotEmpty);
      expect(notifier.shown.single.title, '#trail');
      expect(others(), isEmpty);
      expect(keeper.calls.last, 'Connected to Camp');
      expect(await store.setting(otherRadiosSetting), isNull);
      await app.read(connectionProvider.notifier).disconnect();
      await rest();
      expect(inUse(), isA<Disconnected>());
      expect(keeper.calls.last, 'stop');
    });

    test('a damaged list falls back to it', () async {
      await connectCamp();
      app.dispose();
      await rest(20);
      for (final bad in ['{', '[1]', '[{"target":{}}]', '"x"', '{"a":1}']) {
        expect(decodeOtherRadios(bad), isEmpty, reason: bad);
      }
      await store.saveSetting(otherRadiosSetting, '[{"target":');
      app = launch();
      await until(() => inUse() is Connected);
      expect(keyInUse(), camp.hexKey);
      expect(others(), isEmpty);
      // Left as it is until the person changes something.
      expect(await store.setting(otherRadiosSetting), '[{"target":');
    });
  });

  group('Adding', () {
    test('leaves the one in use alone', () async {
      await connectCamp();
      final link = camp.radio.link;
      await add('ridge', ridge);
      await add('lake', lake);
      expect(keyInUse(), camp.hexKey);
      expect(camp.radios, hasLength(1));
      expect(camp.radio.link, same(link));
      expect(radios().add(ble('fourth')), RadioRefusal.full);
      expect(connector.most, 1); // one after the other
      expect(keeper.calls.last, '3 of 3 radios connected');
    });

    test('puts it in use when there is none', () async {
      expect(radios().add(ble('ridge')), isNull);
      await until(() => inUse() is Connected);
      expect(keyInUse(), ridge.hexKey);
      expect(others(), isEmpty);
    });

    test('the same radio is turned down, however it is reached', () async {
      connector.shelf['camp.local'] = camp;
      connector.shelf['ridge.local'] = ridge;
      await connectCamp();
      expect(radios().add(ble('camp')), RadioRefusal.already);
      final before = camp.radio;
      camp.queue.add([]); // would be taken if it were let in
      camp.queue.clear();
      expect(radios().add(const TcpTarget(host: 'camp.local')), isNull);
      await until(() => others().single.state is Disconnected, 'turned down');
      final refused = others().single;
      expect(refused.radioKey, isNull);
      expect((refused.state as Disconnected).error, contains('already'));
      expect(camp.radio, isNot(before)); // the second link was closed
      expect(before.link.sent, isNotEmpty);
      expect(inUse(), isA<Connected>());
      expect(await store.setting(otherRadiosSetting), isNull);
      await radios().remove(refused.id);

      await add('ridge', ridge);
      expect(radios().add(ble('ridge')), RadioRefusal.already);
      expect(radios().add(const TcpTarget(host: 'ridge.local')), isNull);
      await until(() => others().last.state is Disconnected);
      expect(others().first.connected, isTrue);
    });

    test('a radio turned down keeps the messages it holds', () async {
      connector.shelf['camp.local'] = camp;
      await connectCamp();
      camp.queue.add(const [99]);
      radios().add(const TcpTarget(host: 'camp.local'));
      await until(() => others().single.state is Disconnected);
      expect(
        camp.radio.link.sentCodes,
        isNot(contains(CommandCode.syncNextMessage)),
      );
    });

    test('takes one radio by USB in all', () async {
      connector.shelf['port'] = ridge;
      const usb = UsbTarget.saved(id: 'port', label: 'port');
      await connectCamp();
      expect(radios().add(usb), isNull);
      await until(() => others().single.connected);
      expect(
        radios().add(const UsbTarget.saved(id: 'other', label: 'other')),
        RadioRefusal.usb,
      );
    });

    test('waits out a firmware update', () async {
      await rest(20);
      app.dispose();
      app = launch(updating: true);
      await connectCamp();
      expect(radios().add(ble('ridge')), RadioRefusal.firmware);
    });

    test('one that fails at first says why and can be tried again', () async {
      await connectCamp();
      ridge.outOfReach = true;
      radios().add(ble('ridge'));
      await until(() => others().single.state is Disconnected);
      await rest();
      expect(ridge.tries, 1); // the person decides
      expect((others().single.state as Disconnected).error, isNotNull);
      ridge.outOfReach = false;
      radios().resume(others().single.id);
      await until(() => others().single.connected);
    });

    test('one removed while connecting is let go of', () async {
      await connectCamp();
      ridge.hold = Completer();
      radios().add(ble('ridge'));
      await until(() => ridge.tries == 1);
      await radios().remove(others().single.id);
      expect(others(), isEmpty);
      ridge.hold!.complete();
      ridge.hold = null;
      await rest();
      expect(others(), isEmpty);
      await expectLater(ridge.radio.link.done, completes);
      expect(await store.setting(otherRadiosSetting), isNull);
      expect(await store.radio(ridge.hexKey), isNull);
    });
  });

  group('The others', () {
    test('store, count and alert, each for its own radio', () async {
      await connectCamp();
      await add('ridge', ridge);
      await add('lake', lake);
      camp.hearsDirect('to camp');
      ridge.hearsDirect('to ridge');
      lake.hearsPost('Sam: biting', slot: 0);
      await until(() => notifier.shown.length == 3);
      final sam = Threads.direct('01' * 32);
      expect(await chat(camp, sam), ['to camp']);
      expect(await chat(ridge, sam), ['to ridge']);
      expect(await chat(lake, 'c:0'), ['biting']);
      expect(
        {for (final n in notifier.shown) n.title},
        {'Sam · Camp', 'Sam · Ridge Relay', 'Fishing · Lake'},
      );
      for (final key in [camp.hexKey, ridge.hexKey, lake.hexKey]) {
        app.listen(radioUnreadProvider(key), (_, _) {});
      }
      app.listen(allUnreadProvider, (_, _) {});
      await until(() => app.read(allUnreadProvider) == 3);
      expect(app.read(radioUnreadProvider(ridge.hexKey)), 1);
    });

    test('one post heard by two radios alerts once', () async {
      await connectCamp();
      await add('ridge', ridge);
      camp.hearsPost('Sam: at the gate', slot: 1);
      ridge.hearsPost('Sam: at the gate', slot: 2);
      await rest(150);
      expect(notifier.shown, hasLength(1));
      expect(await chat(camp, 'c:1'), ['at the gate']);
      expect(await chat(ridge, 'c:2'), ['at the gate']);
      // The same words another time are news again.
      ridge.hearsPost('Sam: at the gate', slot: 2, at: 1700000060);
      await until(() => notifier.shown.length == 2);
    });

    test('three radios at the same moment', () async {
      lake.channels[1] = ('Walks', List.filled(16, 0x11));
      await connectCamp();
      await add('ridge', ridge);
      await add('lake', lake);
      for (var i = 0; i < 5; i++) {
        camp.hearsPost('Sam: walk $i', at: 1700000000 + i);
        ridge.hearsPost('Sam: walk $i', slot: 2, at: 1700000000 + i);
        lake.hearsPost('Sam: walk $i', at: 1700000000 + i);
      }
      await rest(300);
      expect(await chat(camp, 'c:1'), hasLength(5));
      expect(await chat(ridge, 'c:2'), hasLength(5));
      expect(await chat(lake, 'c:1'), hasLength(5));
      // A busy channel sums up on its own, but nothing is told twice.
      final told = [for (final n in notifier.shown) n.body];
      expect(told, isNotEmpty);
      expect(told.toSet(), hasLength(told.length));
    });

    test('a post muted on one radio still alerts from the other', () async {
      await connectCamp();
      await add('ridge', ridge);
      await store.setAlerts(camp.hexKey, 'c:1', ChatAlerts.none);
      camp.hearsPost('Sam: at the gate', slot: 1);
      ridge.hearsPost('Sam: at the gate', slot: 2);
      await until(() => notifier.shown.isNotEmpty);
      expect(notifier.shown.single.radioKey, ridge.hexKey);
    });

    test('an SOS on any of them raises the alarm', () async {
      await connectCamp();
      await add('ridge', ridge);
      await store.setAlerts(ridge.hexKey, 'c:0', ChatAlerts.mentions);
      ridge.hearsPost('Sam: SOS - I need help.', slot: 0);
      await until(() => notifier.shown.isNotEmpty);
      expect(notifier.shown.single.kind, AlertKind.safety);
      ridge.hearsPost(
        'Sam: Missed check-in. No reply from me.',
        slot: 0,
        at: 1700000200,
      );
      await until(() => notifier.shown.length == 2);
      expect(notifier.shown.last.kind, AlertKind.safety);
    });

    test('an emergency message on any of them raises the alarm', () async {
      await connectCamp();
      await add('ridge', ridge);
      await store.setAlerts(ridge.hexKey, 'c:0', ChatAlerts.mentions);
      ridge.hearsPost('Sam: MECP/1/M01 at the ford', slot: 0);
      await until(() => notifier.shown.isNotEmpty);
      expect(notifier.shown.single.kind, AlertKind.safety);
      ridge.hearsPost(
        'Sam: Missed check-in. No reply from me.',
        slot: 0,
        at: 1700000200,
      );
      await until(() => notifier.shown.length == 2);
      expect(notifier.shown.last.kind, AlertKind.safety);
    });

    test('send what waits for them, but not under the cover', () async {
      await connectCamp();
      await add('ridge', ridge);
      await store.saveWaiting(ridge.hexKey, thread: 'c:2', body: 'one');
      await until(() => ridge.sentTexts.contains('one'));
      app.read(coverModeProvider.notifier).raise();
      await store.saveWaiting(ridge.hexKey, thread: 'c:2', body: 'two');
      await rest();
      expect(ridge.sentTexts, ['one']);
      app.read(coverModeProvider.notifier).drop();
      await until(() => ridge.sentTexts.contains('two'));
      expect(ridge.sentTexts, ['one', 'two']);
      expect(camp.sentTexts, isEmpty);
    });

    test('one drops and comes back while the others work', () async {
      await connectCamp();
      await add('ridge', ridge);
      await add('lake', lake);
      ridge.outOfReach = true;
      ridge.drop();
      await until(() => others().first.state is Reconnecting);
      expect(keeper.calls.last, '2 of 3 radios connected');
      camp.hearsPost('Sam: still here');
      lake.hearsPost('Sam: me too', slot: 0);
      await until(() => notifier.shown.length == 2);
      expect(keyInUse(), camp.hexKey);
      ridge.queue.add([]); // replaced below by a real one
      ridge.queue.clear();
      ridge.radios.clear();
      ridge.hearsDirect('while you were gone');
      ridge.outOfReach = false;
      await until(() => others().first.connected);
      await until(
        () => notifier.shown.any(
          (n) => n.title == 'Ridge Relay' && n.body.startsWith('1 message'),
        ),
        'told of what came meanwhile',
      );
    });

    test('the one in use drops while the others work', () async {
      await connectCamp();
      await add('ridge', ridge);
      camp.outOfReach = true;
      camp.drop();
      await until(() => inUse() is Reconnecting);
      ridge.hearsDirect('hello');
      await until(() => notifier.shown.isNotEmpty);
      await rest();
      expect(keyInUse(), camp.hexKey); // it doesn't take over by itself
      camp.outOfReach = false;
      await until(() => inUse() is Connected);
      expect(others().single.connected, isTrue);
    });

    test('paused ones stay paused after a restart, others connect', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      await add('lake', lake);
      await radios().pause(r.id);
      await rest();
      expect(ridge.tries, 1);
      app.dispose();
      await rest(20);
      app = launch();
      await until(() => inUse() is Connected && others().last.connected);
      expect(keyInUse(), camp.hexKey);
      expect(ridge.tries, 1);
      expect(others().first.state, isA<Disconnected>());
      radios().resume(others().first.id);
      await until(() => others().first.connected);
    });

    test('a restored list waits for the next start to connect', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      final saved = await store.setting(otherRadiosSetting);
      await radios().remove(r.id);
      await store.saveSetting(otherRadiosSetting, saved!);
      await radios().readAgain();
      await rest();
      expect(others().single.radioKey, ridge.hexKey);
      expect(others().single.state, isA<Disconnected>());
      expect(ridge.tries, 1);
    });

    test('removing one keeps its messages', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      ridge.hearsPost('Sam: keep me', slot: 2);
      await until(() => notifier.shown.isNotEmpty);
      await radios().remove(r.id);
      expect(others(), isEmpty);
      expect(await store.setting(otherRadiosSetting), isNull);
      expect(await chat(ridge, 'c:2'), ['keep me']);
      expect(keeper.calls.last, 'Connected to Camp');
    });
  });

  group('Using another one', () {
    test('trades places without closing either', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      final seen = <Type>[];
      app.listen(connectionProvider, (_, s) => seen.add(s.runtimeType));
      expect(await radios().use(r.id), isNull);
      expect(seen, [ViewingSaved, Connected]); // one went, another came
      expect(keyInUse(), ridge.hexKey);
      expect(others().single.radioKey, camp.hexKey);
      expect(others().single.connected, isTrue);
      expect(app.read(radioSwitchesProvider), 1);
      expect([camp.tries, ridge.tries], [1, 1]);
      // Both still work, and the one now in use is told apart.
      camp.hearsPost('Sam: to camp');
      ridge.hearsPost('Sam: to ridge', slot: 0, at: 1700000009);
      await until(() => notifier.shown.length == 2);
      final last = jsonDecode(
        (await store.setting(ConnectionController.lastRadioSetting))!,
      ) as Map;
      expect(last['radioKey'], ridge.hexKey);
      expect(
        decodeOtherRadios(await store.setting(otherRadiosSetting))
            .single
            .radioKey,
        camp.hexKey,
      );
      // And back again, also when the first one drops.
      expect(await radios().useKey(camp.hexKey), isNull);
      ridge.drop();
      await until(() => ridge.tries == 2 && others().single.connected);
      expect(keyInUse(), camp.hexKey);
      camp.drop();
      await until(() => camp.tries == 2 && inUse() is Connected);
    });

    test('loses no message that comes in at that moment', () async {
      await connectCamp();
      await add('ridge', ridge);
      const rounds = 6;
      for (var i = 0; i < rounds; i++) {
        final next = others().single.id;
        camp.hearsDirect('camp $i', at: 1700001000 + i);
        ridge.hearsDirect('ridge $i', at: 1700002000 + i);
        final switching = radios().use(next);
        camp.hearsDirect('camp late $i', at: 1700003000 + i);
        ridge.hearsDirect('ridge late $i', at: 1700004000 + i);
        expect(await switching, isNull);
      }
      await until(() => notifier.shown.length >= rounds * 4);
      await rest();
      expect(
        [for (final n in notifier.shown) n.body]..sort(),
        [
          for (var i = 0; i < rounds; i++)
            for (final who in ['camp', 'ridge']) ...['$who $i', '$who late $i'],
        ]..sort(),
      );
    });

    test('a message being sent goes on, and is confirmed', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      final sync = (inUse() as Connected).sync;
      final to = PublicKey.fromHex('01' * 32);
      final sending = sync.sendDirect(to, 'on its way');
      expect(await radios().use(r.id), isNull);
      final id = await sending;
      expect((await store.message(id))!.status, MessageStatus.sent);
      camp.radio.link.emit([
        PushCode.sendConfirmed,
        ...[0x34, 0x12, 0, 0],
        ...[0, 0, 0, 0],
      ]);
      for (var i = 0; i < 100; i++) {
        if ((await store.message(id))!.status == MessageStatus.delivered) break;
        await rest(5);
      }
      expect((await store.message(id))!.status, MessageStatus.delivered);
      expect(camp.sentTexts, ['on its way']);
      expect(ridge.sentTexts, isEmpty);
    });

    test('what waits goes out once, on its own radio', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      for (var i = 0; i < 4; i++) {
        await store.saveWaiting(camp.hexKey, thread: 'c:1', body: 'c$i');
        await store.saveWaiting(ridge.hexKey, thread: 'c:2', body: 'r$i');
      }
      await radios().use(r.id);
      await until(
        () => camp.sentTexts.length >= 4 && ridge.sentTexts.length >= 4,
      );
      await rest();
      expect(camp.sentTexts, ['c0', 'c1', 'c2', 'c3']);
      expect(ridge.sentTexts, ['r0', 'r1', 'r2', 'r3']);
    });

    test('works while either is being got back', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      ridge.outOfReach = true;
      ridge.drop();
      await until(() => others().single.state is Reconnecting);
      expect(await radios().use(r.id), isNull);
      expect(inUse(), isA<Reconnecting>());
      expect(others().single.connected, isTrue);
      ridge.outOfReach = false;
      await until(() => inUse() is Connected);
      camp.drop();
      expect(await radios().use(others().single.id), isNull);
      await until(() => inUse() is Connected && others().single.connected);
      expect(keyInUse(), camp.hexKey);
    });

    test('a radio that drops while places are traded comes back', () async {
      await connectCamp();
      await add('ridge', ridge);
      for (var i = 0; i < 4; i++) {
        final next = others().single;
        final switching = radios().use(next.id);
        (i.isEven ? camp : ridge).drop();
        expect(await switching, isNull);
        await until(
          () => inUse() is Connected && others().single.connected,
          'both back, round $i',
        );
        expect(keyInUse(), next.radioKey);
      }
      expect(
        {keyInUse(), others().single.radioKey},
        {camp.hexKey, ridge.hexKey},
      );
    });

    test('is refused with a reason during an SOS', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      await app.read(safetyProvider.future);
      await app.read(safetyProvider.notifier).setTarget('c:1');
      await app.read(safetyProvider.notifier).sendSos();
      expect(await radios().use(r.id), RadioRefusal.sos);
      expect(await radios().removeInUse(), RadioRefusal.sos);
      expect(keyInUse(), camp.hexKey);
      await app.read(safetyProvider.notifier).endSos();
      expect(await radios().use(r.id), isNull);
    });

    test('is refused while a network scan has the radio away', () async {
      await connectCamp();
      final r = await add('ridge', ridge);
      final session = (inUse() as Connected).sync.session;
      session.away = AwayReason.scanning;
      expect(await radios().use(r.id), RadioRefusal.scan);
      session.away = null;
      expect(await radios().use(r.id), isNull);
    });

    test('one being connected for the first time is not ready', () async {
      await connectCamp();
      ridge.hold = Completer();
      radios().add(ble('ridge'));
      expect(await radios().use(others().single.id), RadioRefusal.notReady);
      ridge.hold!.complete();
      await until(() => others().single.connected);
    });

    test('removing the one in use hands over first', () async {
      await connectCamp();
      await add('ridge', ridge);
      expect(await radios().removeInUse(), isNull);
      expect(keyInUse(), ridge.hexKey);
      expect(others(), isEmpty);
      expect(await store.radio(camp.hexKey), isNotNull);
    });

    test('disconnecting by hand hands over, and stays off', () async {
      await connectCamp();
      await add('ridge', ridge);
      await app.read(connectionProvider.notifier).disconnect();
      await until(() => inUse() is Connected);
      expect(keyInUse(), ridge.hexKey);
      await until(() => others().isNotEmpty);
      expect(others().single.radioKey, camp.hexKey);
      expect(others().single.state, isA<Disconnected>());
      await rest();
      expect(camp.tries, 1);
    });

    test('connecting to another one instead isn’t cut short', () async {
      await connectCamp();
      await add('ridge', ridge);
      final connection = app.read(connectionProvider.notifier);
      await connection.disconnect();
      await connection.connect(ble('lake'));
      await rest(100);
      expect(keyInUse(), lake.hexKey);
      expect(others().single.radioKey, ridge.hexKey);
      // One of the list is simply put in use.
      await connection.disconnect();
      await connection.connect(ble('ridge'));
      expect(keyInUse(), ridge.hexKey);
      expect(ridge.tries, 1);
    });

    test('a radio connected another way leaves the list', () async {
      connector.shelf['ridge.local'] = ridge;
      await connectCamp();
      await add('ridge', ridge);
      final connection = app.read(connectionProvider.notifier);
      await connection.disconnect();
      await connection.connect(const TcpTarget(host: 'ridge.local'));
      await until(() => inUse() is Connected);
      expect(keyInUse(), ridge.hexKey);
      expect(others(), isEmpty);
    });
  });

  group('Calls for help', () {
    Future<Safety> ready({required bool all}) async {
      await connectCamp();
      await add('ridge', ridge);
      await add('lake', lake);
      await app.read(safetyProvider.future);
      final safety = app.read(safetyProvider.notifier);
      await safety.setTarget('c:1');
      await app.read(sosOnAllProvider.future);
      if (all) await app.read(sosOnAllProvider.notifier).set(true);
      return safety;
    }

    test('go out on the radio in use only, unless chosen', () async {
      final safety = await ready(all: false);
      await safety.sendSos();
      await rest();
      expect(camp.sentTexts.single, startsWith('SOS - '));
      expect([...ridge.sentTexts, ...lake.sentTexts], isEmpty);
    });

    test('go out on all with the same channel, by its key', () async {
      final safety = await ready(all: true);
      await safety.sendSos();
      await until(() => ridge.sentTexts.isNotEmpty);
      expect(camp.sentTexts, ridge.sentTexts);
      expect(lake.sentTexts, isEmpty); // it doesn't have that channel
      expect((await store.watchThread(ridge.hexKey, 'c:2').first), isNotEmpty);
      await safety.endSos();
      await until(() => ridge.sentTexts.length == 2);
      expect(ridge.sentTexts.last, contains('safe'));
    });

    test('count as sent when only another radio could', () async {
      final safety = await ready(all: true);
      camp.outOfReach = true;
      camp.drop();
      await until(() => inUse() is Reconnecting);
      await safety.sendSos();
      expect(app.read(safetyProvider).value!.sosActive, isTrue);
      expect(ridge.sentTexts, hasLength(1));
      // The one in use sends it as soon as it is back.
      camp.outOfReach = false;
      await until(() => camp.sentTexts.isNotEmpty, 'sent on camp too');
    });

    test('still fail when no radio could send them', () async {
      final safety = await ready(all: false);
      camp.outOfReach = true;
      camp.drop();
      await until(() => inUse() is Reconnecting);
      await expectLater(safety.sendSos(), throwsA(isA<SafetyException>()));
      expect(app.read(safetyProvider).value!.sosActive, isFalse);
    });

    test(
      'heard by one’s own other radio are neither news nor an answer',
      () async {
        final safety = await ready(all: false);
        await safety.sendSos();
        final sent = (await store.watchThread(camp.hexKey, 'c:1').first).single;
        ridge.hearsPost('Camp: ${sent.body}', slot: 2, at: sent.sentAt);
        await until(() => ridge.radio.queue.isEmpty);
        await rest(100);
        expect(notifier.shown, isEmpty);
        expect(app.read(safetyProvider).value!.sosAnsweredBy, isNull);
        expect((await store.watchUnreadCounts(ridge.hexKey).first), isEmpty);
      },
    );

    test('are answered on any radio', () async {
      final safety = await ready(all: false);
      await safety.sendSos();
      ridge.hearsPost('Sam: SOS seen, coming', slot: 2);
      await until(() => app.read(safetyProvider).value!.sosAnsweredBy != null);
      expect(app.read(safetyProvider).value!.sosAnsweredBy, 'Sam');
    });

    test('go to the same people once another radio is in use', () async {
      final safety = await ready(all: false);
      String? target() => app.read(safetyProvider).value!.target;
      expect(await radios().useKey(ridge.hexKey), isNull);
      expect(target(), 'c:2'); // the same key in another place
      expect(app.read(safetyMovedProvider), isNull);
      // This one has no such channel. Nobody is better than strangers.
      expect(await radios().useKey(lake.hexKey), isNull);
      expect(target(), isNull);
      expect(app.read(safetyMovedProvider), lake.hexKey);
      await safety.setTarget('c:0');
      expect(await radios().useKey(camp.hexKey), isNull);
      expect(target(), 'c:1'); // as it was for this one
      expect(await radios().useKey(lake.hexKey), isNull);
      expect(target(), 'c:0');
    });
  });
}
