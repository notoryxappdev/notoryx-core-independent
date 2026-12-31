import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/tak_cot.dart';
import 'package:notoryx_core/app/tak_feed.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

/// Stands in for the network: remembers what was sent, and hands over what
/// a test says arrived.
class FakeTakSocket implements TakSocket {
  FakeTakSocket(this.port);

  final int port;
  final sent = <({String xml, String host, int port})>[];
  final groups = <String>[];
  final _arriving = StreamController<Uint8List>.broadcast();
  bool closed = false;
  bool canJoin = true;
  Object? sendError;

  void arrive(String xml) => _arriving.add(utf8.encode(xml));

  @override
  Future<int> send(List<List<int>> datagrams, String host, int port) async {
    if (sendError case final error?) throw error;
    for (final d in datagrams) {
      sent.add((xml: utf8.decode(d), host: host, port: port));
    }
    return datagrams.length;
  }

  @override
  Stream<Uint8List> get datagrams => _arriving.stream;

  @override
  bool join(String group) {
    groups.add(group);
    return canJoin;
  }

  @override
  void close() => closed = true;
}

class _Connection extends ConnectionController {
  _Connection(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;

  void become(RadioConnectionState next) => state = next;
}

String cot(String uid, {String stale = '2026-12-30T09:05:00Z', String? name}) =>
    '<event version="2.0" uid="$uid" type="a-f-G-U-C" stale="$stale">'
    '<point lat="46.5" lon="7.25"/>'
    '<detail><contact callsign="${name ?? uid}"/></detail></event>';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final now = DateTime.utc(2026, 12, 30, 9);
  final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;

  group('settings', () {
    test('are off, with the usual address and ports', () {
      const c = TakConfig();
      expect(c.enabled, isFalse);
      expect(c.showOnMap, isFalse);
      expect(c.host, '127.0.0.1');
      expect(c.port, 4242);
      expect(c.listenPort, 6969);
      expect(c.joinGroup, isTrue);
      expect(c.canSend, isTrue);
    });

    test('survive saving, and junk reads as off', () {
      const c = TakConfig(
        enabled: true,
        host: 'tak.example.org',
        port: 8087,
        showOnMap: true,
        listenPort: 7000,
        joinGroup: false,
      );
      final back = TakConfig.fromJson(c.toJson());
      expect(back.enabled, isTrue);
      expect(back.host, 'tak.example.org');
      expect(back.port, 8087);
      expect(back.showOnMap, isTrue);
      expect(back.listenPort, 7000);
      expect(back.joinGroup, isFalse);
      for (final junk in ['junk', '[]', '{"enabled":"yes","port":"x"}']) {
        final read = TakConfig.fromJson(junk);
        expect(read.enabled, isFalse, reason: junk);
        expect(read.port, 4242, reason: junk);
      }
      expect(TakConfig.fromJson(null).enabled, isFalse);
    });

    test('any port from 1 to 65535 will do, and a host is needed', () {
      expect(takPortOk(1), isTrue);
      expect(takPortOk(65535), isTrue);
      expect(takPortOk(0), isFalse);
      expect(takPortOk(65536), isFalse);
      expect(takPortOk(-4), isFalse);
      expect(const TakConfig(host: '  ').canSend, isFalse);
      expect(const TakConfig(port: 0).canSend, isFalse);
    });
  });

  test('a real socket carries each datagram on its own', () async {
    final receiver = await UdpTakSocket.open(0) as UdpTakSocket;
    final sender = await UdpTakSocket.open(0);
    addTearDown(receiver.close);
    addTearDown(sender.close);
    final got = <String>[];
    final two = Completer<void>();
    final sub = receiver.datagrams.listen((d) {
      got.add(utf8.decode(d));
      if (got.length == 2 && !two.isCompleted) two.complete();
    });
    addTearDown(sub.cancel);
    final sent = await sender.send(
      [utf8.encode(cot('UNIT-1')), utf8.encode(cot('UNIT-2'))],
      '127.0.0.1',
      receiver.port,
    );
    expect(sent, 2);
    await two.future.timeout(const Duration(seconds: 5));
    expect(got.toSet(), {cot('UNIT-1'), cot('UNIT-2')});
    // Joining a group either works or says no: it never throws.
    expect(receiver.join(takGroup), isA<bool>());
    expect(receiver.join('not an address'), isFalse);
  });

  group('which nodes go out', () {
    SelfInfo self({double? latitude, double? longitude}) => decodeFrame(
      selfInfoFrame(name: 'Base', latitude: latitude, longitude: longitude),
    ) as SelfInfo;

    Contact contact(
      String key, {
      double? latitude = 46.5,
      double? longitude = 7.25,
      int? lastAdvert,
      NodeType type = NodeType.chat,
    }) => Contact(
      radioKey: 'r',
      publicKey: key * 32,
      name: 'Node $key',
      type: type.value,
      flags: 0,
      outPathLength: pathUnknown,
      outPath: Uint8List(0),
      lastAdvert: lastAdvert ?? nowSeconds - 600,
      latitude: latitude,
      longitude: longitude,
      lastModified: 0,
    );

    DiscoveredData heard(String key, {required Duration ago, double? at}) =>
        DiscoveredData(
          radioKey: 'r',
          publicKey: key * 32,
          name: 'Heard $key',
          type: NodeType.repeater.value,
          latitude: at,
          longitude: at,
          lastAdvert: 0,
          heardAt: now.subtract(ago).millisecondsSinceEpoch,
        );

    test('this radio first, then placed nodes heard in the last day', () {
      final nodes = takNodes(
        self: self(latitude: 46, longitude: 7),
        contacts: [
          contact('aa'),
          contact('bb', latitude: null, longitude: null),
          contact('cc', lastAdvert: nowSeconds - 86400 - 60),
          contact('dd', lastAdvert: 0),
          contact('ee', latitude: 0, longitude: 0),
          contact('ff', type: NodeType.sensor, lastAdvert: nowSeconds - 86000),
        ],
        discovered: [
          heard('11', ago: const Duration(hours: 2), at: 10),
          heard('22', ago: const Duration(hours: 25), at: 10),
          heard('33', ago: const Duration(minutes: 1)),
          // Also a contact: sent once, as the contact.
          heard('aa', ago: const Duration(minutes: 1), at: 10),
        ],
        heardTimes: const {},
        now: now,
      );
      expect(
        [for (final n in nodes) n.name],
        ['Base', 'Node aa', 'Node ff', 'Heard 11'],
      );
      expect(nodes.first.heard, isNull);
      expect(nodes[2].type, NodeType.sensor);
    });

    test('a contact this phone heard counts though its advert is old', () {
      final nodes = takNodes(
        self: self(),
        contacts: [contact('cc', lastAdvert: 0)],
        discovered: const [],
        heardTimes: {'cc' * 32: now.subtract(const Duration(hours: 3))},
        now: now,
      );
      expect(nodes.single.name, 'Node cc');
    });

    test('a radio with no position is left out', () {
      expect(
        takNodes(
          self: self(),
          contacts: const [],
          discovered: const [],
          heardTimes: const {},
          now: now,
        ),
        isEmpty,
      );
    });

    test('never more than the limit in one round', () {
      final nodes = takNodes(
        self: self(latitude: 1, longitude: 1),
        contacts: const [],
        discovered: [
          for (var i = 0; i < takMostSent + 50; i++)
            DiscoveredData(
              radioKey: 'r',
              publicKey: i.toRadixString(16).padLeft(64, '0'),
              name: 'n$i',
              type: 1,
              latitude: 1,
              longitude: 1,
              lastAdvert: 0,
              heardAt: now.millisecondsSinceEpoch,
            ),
        ],
        heardTimes: const {},
        now: now,
      );
      expect(nodes, hasLength(takMostSent));
    });

    test('the remarks say the kind and how long ago it was heard', () {
      TakNode node(NodeType type, DateTime? heard) => (
        publicKey: 'ab' * 32,
        name: 'Ridge Relay',
        type: type,
        latitude: 1,
        longitude: 2,
        heard: heard,
      );
      expect(
        takEventFor(
          node(NodeType.repeater, now.subtract(const Duration(minutes: 5))),
          now,
        ),
        contains('<remarks>Repeater, heard 5 min ago</remarks>'),
      );
      expect(
        takEventFor(
          node(NodeType.room, now.subtract(const Duration(hours: 3))),
          now,
        ),
        contains('<remarks>Room server, heard 3 h ago</remarks>'),
      );
      expect(
        takEventFor(node(NodeType.chat, null), now),
        contains('<remarks>Person, this radio</remarks>'),
      );
    });
  });

  group('running', () {
    late MeshDatabase db;
    late MeshStore store;
    late MeshSync sync;
    late ConnectedRadio connected;
    late ProviderContainer container;
    late _Connection connection;
    late List<FakeTakSocket> sockets;
    late List<void Function()> ticks;
    late List<bool> cancelled;
    late List<({Duration wait, void Function() then})> laters;
    late List<bool> groupLock;
    late DateTime clock;
    Object? openError;
    var canJoin = true;

    ProviderContainer newContainer() => ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        safetyClockProvider.overrideWithValue(() => clock),
        connectionProvider.overrideWith(() => connection),
        takSocketProvider.overrideWithValue((port) async {
          if (openError case final error?) throw error;
          final socket = FakeTakSocket(port)..canJoin = canJoin;
          sockets.add(socket);
          return socket;
        }),
        takTickerProvider.overrideWithValue((every, tick) {
          expect(every, const Duration(seconds: 30));
          ticks.add(tick);
          final index = cancelled.length;
          cancelled.add(false);
          return _FakeTimer(() => cancelled[index] = true);
        }),
        takDelayProvider.overrideWithValue((wait, then) {
          final later = (wait: wait, then: then);
          laters.add(later);
          return _FakeTimer(() => laters.remove(later));
        }),
        takGroupLockProvider.overrideWithValue(groupLock.add),
      ],
    );

    setUp(() async {
      clock = now;
      sockets = [];
      ticks = [];
      cancelled = [];
      laters = [];
      groupLock = [];
      openError = null;
      canJoin = true;
      db = MeshDatabase.inMemory();
      store = MeshStore(db, clock: () => clock);
      final link = FakeRadioLink();
      final radio = ScriptedRadio(link)
        ..latitude = 46.1
        ..longitude = 7.1;
      radio.contacts
        ..clear()
        ..addAll([
          contactFrame(
            'Ridge <Relay> & Co',
            keyByte: 0xA1,
            type: NodeType.repeater,
            latitude: 46.5,
            longitude: -7.25,
            lastAdvert: nowSeconds - 300,
          ),
          contactFrame(
            'Old Hut',
            keyByte: 0xB2,
            latitude: 46.6,
            longitude: 7.3,
            lastAdvert: nowSeconds - 3 * 86400,
          ),
          contactFrame('Sam', keyByte: 0xC3, lastAdvert: nowSeconds - 60),
        ]);
      sync = MeshSync(RadioSession(link), store);
      connected = await sync.start(now: now);
      connection = _Connection(
        Connected(
          radio: connected,
          sync: sync,
          target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
        ),
      );
      container = newContainer();
      container.listen(takRunnerProvider, (_, _) {});
      addTearDown(() async {
        container.dispose();
        await sync.stop();
        await db.close();
      });
    });

    Future<void> save(TakConfig config) async {
      await container.read(takSettingsProvider.future);
      await container.read(takSettingsProvider.notifier).save(config);
      await pumpEventQueue(times: 50);
    }

    TakSendStatus status() => container.read(takSendStatusProvider);
    TakHeard heard() => container.read(takHeardProvider);

    /// Lets what arrived be read, and the wait before the map gets it pass.
    Future<void> settle() async {
      await pumpEventQueue(times: 50);
      for (final later in laters.toList()) {
        laters.remove(later);
        later.then();
      }
    }

    test('nothing is opened or sent until it is turned on', () async {
      await container.read(takSettingsProvider.future);
      await pumpEventQueue(times: 50);
      expect(sockets, isEmpty);
      expect(ticks, isEmpty);
      expect(status().running, isFalse);
      expect(heard().listening, isFalse);
    });

    test('sends this radio and each fresh node in its own datagram', () async {
      await save(const TakConfig(enabled: true));
      final socket = sockets.single;
      expect(socket.port, 0);
      expect(socket.sent, hasLength(2));
      expect(
        {for (final d in socket.sent) (d.host, d.port)},
        {('127.0.0.1', 4242)},
      );
      final [own, relay] = socket.sent;
      expect(own.xml, contains('uid="MESHCORE-0102030405060708"'));
      expect(own.xml, contains('type="a-f-G-U-C"'));
      expect(own.xml, contains('lat="46.100000" lon="7.100000"'));
      expect(own.xml, contains('time="2026-12-30T09:00:00.000Z"'));
      expect(own.xml, contains('stale="2026-12-30T09:03:00.000Z"'));
      expect(relay.xml, contains('uid="MESHCORE-a1a1a1a1a1a1a1a1"'));
      expect(relay.xml, contains('type="a-f-G-I-U-T"'));
      expect(relay.xml, contains('lat="46.500000" lon="-7.250000"'));
      expect(relay.xml, contains('callsign="Ridge &lt;Relay&gt; &amp; Co"'));
      expect(relay.xml, contains('Repeater, heard 5 min ago'));
      for (final d in socket.sent) {
        // One whole event each, readable by this app's own reader.
        expect('<event'.allMatches(d.xml), hasLength(1));
        expect(parseCotEvent(utf8.encode(d.xml), now: clock), isNotNull);
      }
      expect(status().running, isTrue);
      expect(status().sent, 2);
      expect(status().at, now);
      expect(status().error, isNull);
    });

    test('sends again on every tick, with the time of that round', () async {
      await save(
        const TakConfig(enabled: true, host: ' tak.test ', port: 8087),
      );
      final socket = sockets.single;
      clock = now.add(const Duration(seconds: 30));
      ticks.single();
      await pumpEventQueue(times: 50);
      expect(socket.sent, hasLength(4));
      expect(socket.sent.last.host, 'tak.test');
      expect(socket.sent.last.port, 8087);
      expect(socket.sent.last.xml, contains('time="2026-12-30T09:00:30.000Z"'));
      expect(status().at, clock);
    });

    test('a failed round is reported and the next one still runs', () async {
      await save(const TakConfig(enabled: true));
      final socket = sockets.single..sendError = StateError('no route');
      ticks.single();
      await pumpEventQueue(times: 50);
      expect(status().error, contains('no route'));
      expect(status().running, isTrue);
      socket.sendError = null;
      ticks.single();
      await pumpEventQueue(times: 50);
      expect(status().error, isNull);
      expect(status().sent, 2);
    });

    test('a socket that won’t open is reported, not thrown', () async {
      openError = StateError('not allowed');
      await save(const TakConfig(enabled: true));
      expect(sockets, isEmpty);
      expect(status().error, contains('not allowed'));
    });

    test('turning it off closes the socket and stops the timer', () async {
      await save(const TakConfig(enabled: true));
      await save(const TakConfig());
      expect(sockets.single.closed, isTrue);
      expect(cancelled, [true]);
      expect(status().running, isFalse);
      expect(status().sent, isNull);
    });

    test('stops when the radio goes and starts again when it’s back', () async {
      await save(const TakConfig(enabled: true));
      connection.become(
        ViewingSaved(radioKey: connected.key, radioName: 'Base'),
      );
      await pumpEventQueue(times: 50);
      expect(sockets.single.closed, isTrue);
      expect(status().running, isFalse);
      connection.become(
        Connected(
          radio: connected,
          sync: sync,
          target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
        ),
      );
      await pumpEventQueue(times: 50);
      expect(sockets, hasLength(2));
      expect(sockets.last.sent, hasLength(2));
    });

    test('nothing goes out to a port that can’t be', () async {
      await save(const TakConfig(enabled: true, port: 70000));
      expect(sockets, isEmpty);
    });

    test('the setting outlives the app', () async {
      await save(
        const TakConfig(enabled: true, host: 'tak.test', showOnMap: true),
      );
      container.dispose();
      container = newContainer();
      final config = await container.read(takSettingsProvider.future);
      expect(config.enabled, isTrue);
      expect(config.host, 'tak.test');
      expect(config.showOnMap, isTrue);
    });

    group('listening', () {
      test('opens the listening port and joins the group', () async {
        await save(const TakConfig(showOnMap: true));
        final socket = sockets.single;
        expect(socket.port, 6969);
        expect(socket.groups, ['239.2.3.1']);
        expect(heard().listening, isTrue);
        expect(heard().error, isNull);
        expect(heard().groupFailed, isFalse);
        // Listening sends nothing.
        expect(socket.sent, isEmpty);
      });

      test('leaves the group alone when told to', () async {
        await save(
          const TakConfig(showOnMap: true, listenPort: 7000, joinGroup: false),
        );
        expect(sockets.single.port, 7000);
        expect(sockets.single.groups, isEmpty);
        expect(heard().groupFailed, isFalse);
      });

      test(
        'says so when the group can’t be joined, and still listens',
        () async {
          canJoin = false;
          await save(const TakConfig(showOnMap: true));
          expect(heard().listening, isTrue);
          expect(heard().groupFailed, isTrue);
        },
      );

      test('a port that can’t be opened is shown as an error', () async {
        openError = StateError('address in use');
        await save(const TakConfig(showOnMap: true));
        expect(heard().listening, isFalse);
        expect(heard().error, contains('address in use'));
        expect(heard().contacts, isEmpty);
      });

      test('keeps the newest position of each sender', () async {
        await save(const TakConfig(showOnMap: true));
        final socket = sockets.single
          ..arrive(cot('UNIT-1', name: 'Kim'))
          ..arrive(cot('UNIT-2', name: 'Lee'))
          ..arrive('rubbish')
          ..arrive(cot('UNIT-1', name: 'Kim 2'));
        await settle();
        expect(
          [for (final c in heard().contacts) c.callsign],
          ['Kim 2', 'Lee'],
        );
        expect(socket.sent, isEmpty);
      });

      test(
        'ignores this app’s own positions and oversized datagrams',
        () async {
          await save(const TakConfig(showOnMap: true));
          sockets.single
            ..arrive(cot('MESHCORE-0102030405060708'))
            ..arrive(cot('meshcore-a1a1a1a1a1a1a1a1'))
            ..arrive('${cot('UNIT-9')}<!--${'x' * takMaxDatagram}-->');
          await pumpEventQueue(times: 20);
          expect(heard().contacts, isEmpty);
        },
      );

      test('drops positions once they are stale', () async {
        await save(const TakConfig(showOnMap: true));
        sockets.single
          ..arrive(cot('UNIT-1', stale: '2026-12-30T09:01:00Z'))
          ..arrive(cot('UNIT-2', stale: '2026-12-30T09:10:00Z'))
          ..arrive(cot('UNIT-3', stale: '2026-12-30T08:59:00Z'));
        await settle();
        expect(heard().contacts, hasLength(2));
        clock = now.add(const Duration(minutes: 2));
        ticks.single();
        expect([for (final c in heard().contacts) c.uid], ['UNIT-2']);
        clock = now.add(const Duration(minutes: 10));
        ticks.single();
        expect(heard().contacts, isEmpty);
      });

      test('never keeps more than the limit', () async {
        await save(const TakConfig(showOnMap: true));
        final socket = sockets.single;
        // The first one claims to last longest, and still makes room: it
        // was heard from longest ago.
        socket.arrive(cot('UNIT-first', stale: '2026-12-30T09:59:00Z'));
        for (var i = 0; i < takMostShown + 20; i++) {
          socket.arrive(cot('UNIT-$i'));
        }
        await settle();
        final uids = {for (final c in heard().contacts) c.uid};
        expect(uids, hasLength(takMostShown));
        expect(uids, isNot(contains('UNIT-first')));
        expect(uids, isNot(contains('UNIT-19')));
        expect(uids, contains('UNIT-20'));
        expect(uids, contains('UNIT-${takMostShown + 19}'));
      });

      test(
        'a flood claiming a long life can’t push out who is there',
        () async {
          await save(const TakConfig(showOnMap: true));
          final socket = sockets.single;
          for (var i = 0; i < takMostShown; i++) {
            socket.arrive(cot('FAKE-$i', stale: '2026-12-31T09:00:00Z'));
          }
          // Two real ones that last a few minutes, and keep reporting.
          socket
            ..arrive(cot('UNIT-1', name: 'Kim'))
            ..arrive(cot('UNIT-2', name: 'Lee'))
            ..arrive(cot('UNIT-1', name: 'Kim'))
            ..arrive(cot('UNIT-3', name: 'Ola'));
          await settle();
          final uids = {for (final c in heard().contacts) c.uid};
          expect(uids, hasLength(takMostShown));
          expect(uids, containsAll(['UNIT-1', 'UNIT-2', 'UNIT-3']));
          // And the made up ones are gone within the hour.
          clock = now.add(const Duration(hours: 1));
          ticks.single();
          expect(heard().contacts, isEmpty);
        },
      );

      test('the map gets the list at most once a second', () async {
        await save(const TakConfig(showOnMap: true));
        var published = 0;
        container.listen(
          takHeardProvider.select((h) => h.contacts),
          (_, _) => published++,
        );
        final socket = sockets.single;
        for (var i = 0; i < 200; i++) {
          socket.arrive(cot('UNIT-$i'));
        }
        await pumpEventQueue(times: 50);
        // The first shows at once; the rest wait for one later hand over.
        expect(published, 1);
        expect(heard().contacts, hasLength(1));
        expect(laters, hasLength(1));
        expect(laters.single.wait, const Duration(seconds: 1));
        await settle();
        expect(published, 2);
        expect(heard().contacts, hasLength(200));
        // After a second of quiet the next one shows at once again.
        clock = clock.add(const Duration(seconds: 1));
        socket.arrive(cot('UNIT-late'));
        await pumpEventQueue(times: 50);
        expect(published, 3);
        expect(laters, isEmpty);
      });

      test('holds the phone’s group traffic open only while listening on the '
          'group', () async {
        await save(const TakConfig(showOnMap: true));
        expect(groupLock, [true]);
        await save(const TakConfig());
        expect(groupLock, [true, false]);
        await save(const TakConfig(showOnMap: true, joinGroup: false));
        expect(groupLock, [true, false]);
      });

      test('turning it off closes the port and clears the map', () async {
        await save(const TakConfig(showOnMap: true));
        sockets.single
          ..arrive(cot('UNIT-1'))
          ..arrive(cot('UNIT-2'));
        await pumpEventQueue(times: 20);
        expect(heard().contacts, hasLength(1));
        expect(laters, hasLength(1));
        await save(const TakConfig());
        // The wait for the second one was called off too.
        expect(laters, isEmpty);
        expect(sockets.single.closed, isTrue);
        expect(heard().listening, isFalse);
        expect(heard().contacts, isEmpty);
      });

      test('works with no radio, and beside sending', () async {
        connection.become(const Disconnected());
        await save(const TakConfig(enabled: true, showOnMap: true));
        expect([for (final s in sockets) s.port], [6969]);
        expect(heard().listening, isTrue);
      });
    });
  });
}

class _FakeTimer implements Timer {
  _FakeTimer(this._onCancel);

  final void Function() _onCancel;
  bool _active = true;

  @override
  void cancel() {
    _active = false;
    _onCancel();
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}
