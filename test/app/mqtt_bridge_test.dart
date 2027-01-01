// The connection to a server: when it is made and given up, what goes out
// and what is held back, and what comes in. No test here uses a network.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/internet_posts.dart';
import 'package:notoryx_core/app/mqtt_bridge.dart';
import 'package:notoryx_core/app/mqtt_packets.dart';
import 'package:notoryx_core/app/network_stats_share.dart' show OwnRadio;
import 'package:notoryx_core/app/repeater_logins.dart' show loginVaultProvider;
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/memory_login_vault.dart';
import '../support/mesh_packets.dart';
import '../support/mqtt_fakes.dart';
import '../support/offscreen_app.dart';

final _key = 'ab' * 32;
final _secret = Uint8List.fromList(List.filled(16, 0x11));

RxLog _post(int n) => RxLog(
  snr: 5,
  rssi: -90,
  packet: postPacket('Sam: number $n', secret: _secret, at: 1000 + n),
);

/// A direct message, which only its two ends can read.
RxLog _directMessage() => RxLog(
  snr: 5,
  rssi: -90,
  packet: Uint8List.fromList([
    (2 << 2) | 1,
    0,
    0x01,
    0x02,
    ...List.filled(18, 7),
  ]),
);

const _shares = MqttServer(
  id: 'main',
  name: 'Home',
  enabled: true,
  host: 'mqtt.example.org',
  region: 'XYZ',
  share: true,
);

MqttServer _named(String name) =>
    MqttServer.fromJson({..._shares.toJson(), 'name': name})!;

/// One session with everything around it made up.
class _Rig {
  _Rig(this.time, MqttServer server, {MemoryLoginVault? vault})
    : broker = FakeBroker() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        loginVaultProvider.overrideWithValue(vault ?? MemoryLoginVault()),
      ],
    );
    session = open(server);
  }

  final FakeAsync time;
  final FakeBroker broker;
  final db = MeshDatabase.inMemory();
  late final store = MeshStore(db);
  late final ProviderContainer container;
  late MqttSession session;
  bool wifi = true;
  bool signs = true;
  int signed = 0;
  MqttStatus status = const MqttStatus();
  final heard = <MqttHeard>[];
  final log = <String>[];

  MqttSession open(MqttServer server) => MqttSession(
    server: server,
    radioKey: _key,
    tools: MqttSessionTools(
      store: store,
      editor: container.read(mqttServerEditorProvider),
      sink: broker.sink,
      onWifi: () async => wifi,
      clock: () => DateTime.utc(2026, 12, 31).add(time.elapsed),
      sign: (data) async {
        if (!signs) throw StateError('no');
        signed++;
        return List.filled(64, 1);
      },
      self: () => null,
      device: () => null,
      mayBeOwn: (raw) => mqttMayBeOwn(raw, [
        OwnRadio(key: _key, name: 'Ridge Relay', channelSecrets: [_secret]),
      ]),
      version: () async => '1.2.3',
      log: log.add,
      onStatus: (s) => status = s,
      onHeard: heard.add,
    ),
  );

  void start() {
    unawaited(session.start());
    pass();
  }

  void pass([Duration by = const Duration(milliseconds: 500)]) =>
      time.elapse(by);
}

void _run(
  MqttServer server,
  void Function(_Rig rig) body, {
  MemoryLoginVault? vault,
}) => fakeAsync((time) {
  final rig = _Rig(time, server, vault: vault);
  body(rig);
  unawaited(rig.session.close(goodbye: false));
  time.elapse(const Duration(seconds: 1));
});

void main() {
  test('says it is there, then sends what it heard, oldest first', () {
    _run(_shares, (rig) {
      rig.start();
      expect(rig.status.phase, MqttPhase.connected);
      final hello = rig.broker.sent.single;
      expect(hello.topic, 'meshcore/XYZ/${_key.toUpperCase()}/status');
      expect(hello.retain, isTrue);
      expect(jsonDecode(hello.message), containsPair('status', 'online'));
      final will = rig.broker.dials.single.will!;
      expect(will.topic, hello.topic);
      expect(jsonDecode(will.message), containsPair('status', 'offline'));

      rig.session
        ..heard(_post(1))
        ..heard(_post(2))
        ..heard(_post(1)); // the same bytes again
      expect(rig.broker.packets, isEmpty, reason: 'not in the first 2 s');
      rig.pass(const Duration(seconds: 3));
      expect(rig.broker.packets, hasLength(2));
      expect(
        jsonDecode(rig.broker.packets.first),
        containsPair('raw', toHex(_post(1).packet).toUpperCase()),
      );
      expect(rig.status.sent, 2);
    });
  });

  test('direct traffic and the person’s own each need their own yes', () {
    final ownPost = RxLog(
      snr: 5,
      rssi: -90,
      packet: postPacket('Ridge Relay: hello', secret: _secret, at: 9),
    );
    final all = _shares.toJson();
    for (final (extra, count) in [
      (const <String, Object?>{}, 1),
      ({'shareDirect': true}, 2),
      ({'shareOwn': true}, 2),
      ({'shareDirect': true, 'shareOwn': true}, 3),
      ({'share': false, 'shareDirect': true, 'shareOwn': true}, 0),
    ]) {
      _run(MqttServer.fromJson({...all, ...extra})!, (rig) {
        rig.start();
        rig.session
          ..heard(_post(1))
          ..heard(_directMessage())
          ..heard(ownPost);
        rig.pass(const Duration(seconds: 3));
        expect(rig.broker.packets, hasLength(count), reason: '$extra');
      });
    }
  });

  test('what could be the person’s own stays here without their yes', () {
    final hash = sha256.convert(_secret).bytes.first;
    final unclear = [
      for (final (kind, payload) in [
        (PayloadKind.groupData, [hash, 1, 2, ...List.filled(16, 3)]),
        (PayloadKind.trace, List.filled(12, 4)),
        (PayloadKind.control, List.filled(6, 5)),
        (PayloadKind.ack, List.filled(4, 6)),
        (PayloadKind.multipart, List.filled(9, 7)),
      ])
        RxLog(snr: 5, rssi: -90, packet: rawPacket(kind, payload)),
    ];
    final others = RxLog(
      snr: 5,
      rssi: -90,
      packet: rawPacket(PayloadKind.groupData, [
        hash ^ 1,
        1,
        2,
        ...List.filled(16, 3),
      ]),
    );
    for (final (own, count) in [(false, 1), (true, 6)]) {
      _run(
        MqttServer.fromJson({
          ..._shares.toJson(),
          'shareDirect': true,
          'shareOwn': own,
        })!,
        (rig) {
          rig.start();
          [...unclear, others].forEach(rig.session.heard);
          rig.pass(const Duration(seconds: 3));
          expect(rig.broker.packets, hasLength(count));
          expect(
            rig.broker.packets.last,
            contains(toHex(others.packet).toUpperCase()),
          );
        },
      );
    }
  });

  test('closing also ends a connection that is still being made', () {
    _run(_shares, (rig) {
      rig.broker.slow = true;
      rig.start();
      expect(rig.broker.dials, hasLength(1));
      expect(rig.broker.cutShort, 0);
      unawaited(rig.session.close(goodbye: false));
      rig.pass();
      expect(rig.broker.cutShort, 1);
      rig.pass(const Duration(minutes: 1));
      expect(rig.broker.dials, hasLength(1));
    });
  });

  test('the log names no server', () {
    _run(_shares, (rig) {
      rig.start();
      rig.broker.problem = MqttProblem.unreachable;
      rig.broker.drop();
      rig.pass(const Duration(seconds: 10));
      expect(rig.log, isNotEmpty);
      final all = rig.log.join('\n');
      expect(all, isNot(contains('Home')));
      expect(all, isNot(contains('example.org')));
    });
  });

  test('what is over the limit waits and isn’t lost', () {
    _run(_shares, (rig) {
      rig.start();
      for (var i = 0; i < 90; i++) {
        rig.session.heard(_post(i));
      }
      rig.pass(const Duration(seconds: 5));
      expect(rig.broker.packets, hasLength(60));
      expect(rig.status.waiting, 30);
      expect(rig.status.limited, isTrue);
      rig.pass(const Duration(minutes: 1));
      expect(rig.broker.packets, hasLength(90));
      expect(rig.status.waiting, 0);
    });
  });

  test(
    'tries again with longer waits, and what it heard meanwhile goes out',
    () {
      _run(_shares, (rig) {
        rig.broker.problem = MqttProblem.unreachable;
        rig.start();
        expect(rig.status.phase, MqttPhase.retrying);
        expect(rig.status.problem, MqttProblem.unreachable);
        rig.session.heard(_post(1));
        // 1 + 2 + 4 + 8 + 16 + 32 + 32 + 32 seconds.
        rig.pass(const Duration(seconds: 128));
        expect(rig.broker.dials, hasLength(9));
        rig.pass(const Duration(minutes: 4));
        expect(rig.broker.dials, hasLength(9));
        rig.pass(const Duration(minutes: 2));
        expect(rig.broker.dials, hasLength(10));
        rig.broker.problem = null;
        rig.session.tryNow();
        rig.pass(const Duration(seconds: 3));
        expect(rig.status.phase, MqttPhase.connected);
        expect(rig.status.problem, isNull);
        expect(rig.broker.packets, hasLength(1));
      });
    },
  );

  test('a lost connection is made again', () {
    _run(_shares, (rig) {
      rig.start();
      rig.broker.drop();
      rig.pass(const Duration(milliseconds: 100));
      expect(rig.status.phase, MqttPhase.retrying);
      rig.pass(const Duration(seconds: 2));
      expect(rig.status.phase, MqttPhase.connected);
    });
  });

  test('a network that comes back is used at once', () {
    _run(_shares, (rig) {
      rig.start();
      rig.broker.problem = MqttProblem.unreachable;
      rig.broker.drop();
      // By now it only tries every five minutes.
      rig.pass(const Duration(minutes: 9));
      expect(rig.status.phase, MqttPhase.retrying);
      final tries = rig.broker.dials.length;
      rig.broker.problem = null;
      rig.pass(const Duration(seconds: 5));
      expect(rig.broker.dials, hasLength(tries));
      rig.session.networkBack(cutOff: false);
      rig.pass();
      expect(rig.status.phase, MqttPhase.connected);

      // One more network changes nothing for a connection that holds; when
      // the one it used is gone, it is made anew.
      final dials = rig.broker.dials.length;
      rig.session.networkBack(cutOff: false);
      rig.pass();
      expect(rig.broker.dials, hasLength(dials));
      rig.session.networkBack(cutOff: true);
      rig.pass();
      expect(rig.broker.dials, hasLength(dials + 1));
      expect(rig.broker.open, 1);
      expect(rig.status.phase, MqttPhase.connected);
    });
  });

  test('a network that comes back does not undo a refused sign-in', () {
    _run(_shares, (rig) {
      rig.broker.problem = MqttProblem.signIn;
      rig.start();
      rig.session.networkBack(cutOff: true);
      rig.pass(const Duration(hours: 1));
      expect(rig.broker.dials, hasLength(1));
      expect(rig.status.phase, MqttPhase.failed);
    });
  });

  test('a refused sign-in or certificate isn’t tried again by itself', () {
    for (final problem in [MqttProblem.signIn, MqttProblem.certificate]) {
      _run(_shares, (rig) {
        rig.broker.problem = problem;
        rig.start();
        expect(rig.status.phase, MqttPhase.failed);
        rig.pass(const Duration(hours: 1));
        expect(rig.broker.dials, hasLength(1));
      });
    }
  });

  test('only on Wi-Fi means nothing goes over anything else', () {
    _run(_shares.copyWith(wifiOnly: true), (rig) {
      rig.wifi = false;
      rig.start();
      expect(rig.status.phase, MqttPhase.waitingForWifi);
      expect(rig.broker.dials, isEmpty);
      rig.wifi = true;
      rig.pass(const Duration(seconds: 31));
      expect(rig.status.phase, MqttPhase.connected);
      rig.wifi = false;
      rig.pass(const Duration(seconds: 31));
      expect(rig.status.phase, MqttPhase.waitingForWifi);
      expect(rig.broker.open, 0);
      // The last thing said was hello, not goodbye.
      expect(rig.broker.sent, hasLength(1));
    });
  });

  test('signs in with a pass from the radio and renews it in time', () {
    final server = MqttServer.fromJson({
      ..._shares.toJson(),
      'signIn': 'token',
    })!;
    _run(server, (rig) {
      rig.start();
      expect(rig.broker.dials.single.username, 'v1_${_key.toUpperCase()}');
      expect(rig.broker.dials.single.password!.split('.'), hasLength(3));
      rig.pass(const Duration(minutes: 54));
      expect(rig.signed, 1);
      // The radio is busy when it is due: tried again, still connected.
      rig.signs = false;
      rig.pass(const Duration(minutes: 1, seconds: 10));
      expect(rig.status.phase, MqttPhase.connected);
      rig.signs = true;
      rig.pass(const Duration(minutes: 1, seconds: 10));
      expect(rig.signed, 2);
      expect(rig.broker.dials, hasLength(2));
      expect(rig.broker.open, 1);
      expect(rig.status.phase, MqttPhase.connected);
    });
  });

  test('a separate key stands in for the radio’s, or nothing does', () {
    final server = MqttServer.fromJson({
      ..._shares.toJson(),
      'separateKey': true,
      'signIn': 'token',
    })!;
    final vault = MemoryLoginVault();
    _run(server, vault: vault, (rig) {
      rig.start();
      final user = rig.broker.dials.single.username!;
      expect(user, isNot(contains(_key.toUpperCase())));
      expect(rig.broker.sent.single.topic, contains(user.substring(3)));
      expect(rig.signed, 0);
      expect(vault.entries.keys, contains('notoryx_mqtt_key_main'));
    });
    _run(server, vault: MemoryLoginVault()..broken = true, (rig) {
      rig.start();
      expect(rig.status.problem, MqttProblem.secureStorage);
      expect(rig.broker.dials, isEmpty);
    });
  });

  test('says goodbye only when asked, and keeps what is waiting', () {
    _run(_shares, (rig) {
      rig.start();
      rig.session.heard(_post(1)); // closed before it could go
      unawaited(rig.session.close(goodbye: true));
      rig.pass();
      expect(
        jsonDecode(rig.broker.sent.last.message),
        containsPair('status', 'offline'),
      );
      expect(rig.broker.open, 0);

      rig.session = rig.open(_shares);
      rig.start();
      rig.pass(const Duration(seconds: 3));
      expect(rig.broker.packets, hasLength(1));

      final before = rig.broker.sent.length;
      unawaited(rig.session.close(goodbye: false));
      rig.pass();
      expect(rig.broker.sent, hasLength(before));
    });
  });

  test('takes in others’ packets once, and refuses the rest', () {
    final server = MqttServer.fromJson({
      'id': 'main',
      'enabled': true,
      'host': 'mqtt.example.org',
      'region': 'XYZ',
      'listen': true,
    })!;
    _run(server, (rig) {
      rig.start();
      expect(rig.broker.topics, ['meshcore/XYZ/+/packets']);
      expect(rig.broker.sent, isEmpty, reason: 'only listening');
      final other = 'cd' * 32;
      rig.broker
        ..tell(other, _post(1))
        ..tell('ef' * 32, _post(1))
        ..tell(_key, _post(2))
        ..tellRaw('meshcore/XYZ/x/packets', '{"type":"PACKET"}')
        ..tellRaw('meshcore/XYZ/x/packets', 'x' * 5000);
      rig.pass();
      expect(rig.heard, hasLength(1));
      expect(rig.status.fresh, 1);
      expect(rig.status.repeats, 2);
      expect(rig.status.refused, 2);
    });
  });

  group('with the app around it', () {
    late OffscreenApp app;
    late FakeBroker broker;

    Future<void> pump() =>
        Future<void>.delayed(const Duration(milliseconds: 150));

    Future<void> open(MqttServer server, {String? earlier}) async {
      broker = FakeBroker();
      app = await OffscreenApp.open(
        overrides: [
          mqttSinkProvider.overrideWithValue(broker.sink),
          loginVaultProvider.overrideWithValue(MemoryLoginVault()),
        ],
      );
      addTearDown(app.close);
      await (earlier == null
          ? app.store.saveSetting(
              mqttServersSetting,
              jsonEncode([server.toJson()]),
            )
          : app.store.saveSetting(mqttSetting, earlier));
      app.container.listen(mqttBridgeProvider, (_, _) {});
      app.container.listen(mqttStatusProvider, (_, _) {});
      await pump();
    }

    test('starts by itself, and ends when the radio goes', () async {
      await open(_shares);
      expect(broker.open, 1);
      app.disconnect();
      await pump();
      await pump();
      expect(broker.open, 0);
      expect(
        jsonDecode(broker.sent.last.message),
        containsPair('status', 'offline'),
      );
      expect(
        app.container.read(mqttStatusProvider)['main']!.phase,
        MqttPhase.waitingForRadio,
      );
    });

    test('the cover ends it without another word', () async {
      await open(_shares);
      expect(broker.open, 1);
      final said = broker.sent.length;
      app.container.read(coverModeProvider.notifier).raise();
      await pump();
      await pump();
      expect(broker.open, 0);
      expect(broker.sent, hasLength(said));
      app.container.read(coverModeProvider.notifier).drop();
      await pump();
      expect(broker.open, 1);
    });

    void hear(RxLog rx) => app.link.emit([
      PushCode.rxLog,
      (rx.snr * 4).round(),
      rx.rssi & 0xFF,
      ...rx.packet,
    ]);

    test('the cover, switching off and removing it also stop a connection '
        'being made', () async {
      await open(_shares);
      final editor = app.container.read(mqttServerEditorProvider);
      for (final (stop, again)
          in <(Future<void> Function(), Future<void> Function())>[
            (
              () async =>
                  app.container.read(coverModeProvider.notifier).raise(),
              () async => app.container.read(coverModeProvider.notifier).drop(),
            ),
            (
              () => editor.setEnabled('main', on: false),
              () => editor.setEnabled('main', on: true),
            ),
            (() => editor.remove('main'), () async {}),
          ]) {
        broker.slow = true;
        broker.drop();
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        final before = broker.cutShort;
        await stop();
        await pump();
        expect(broker.cutShort, before + 1);
        broker.slow = false;
        await again();
        await pump();
        await pump();
      }
    });

    test('what waits goes over to the changed settings, once', () async {
      await open(_shares);
      await Future<void>.delayed(const Duration(seconds: 2));
      for (var i = 0; i < 70; i++) {
        hear(_post(i));
      }
      await pump();
      expect(
        broker.packets,
        hasLength(60),
        reason: 'the rest is over the limit',
      );
      final editor = app.container.read(mqttServerEditorProvider);
      await editor.save(_named('Cabin'));
      await editor.save(_named('Garden'));
      hear(_post(70));
      await Future<void>.delayed(const Duration(seconds: 3));
      final raws = [
        for (final p in broker.packets) (jsonDecode(p) as Map)['raw'],
      ];
      expect(raws, hasLength(71));
      expect(raws.toSet(), hasLength(71));
    });

    test(
      'a packet this app sent again for someone counts as its own',
      () async {
        await open(_shares);
        final resent = _post(1);
        unawaited(
          app.sync.resendPacket(resent.packet).then((_) {}, onError: (_) {}),
        );
        await pump();
        // Back with a hop more, as others passed it on.
        hear(
          RxLog(
            snr: 5,
            rssi: -90,
            packet: postPacket(
              'Sam: number 1',
              secret: _secret,
              at: 1001,
              path: [0x77],
            ),
          ),
        );
        hear(_post(2));
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(broker.packets, hasLength(1));
        expect(
          broker.packets.single,
          contains(toHex(_post(2).packet).toUpperCase()),
        );
      },
    );

    test('a practice radio never starts it', () async {
      broker = FakeBroker();
      app = await OffscreenApp.open(
        overrides: [
          mqttSinkProvider.overrideWithValue(broker.sink),
          mqttPracticeRadioProvider.overrideWithValue(true),
        ],
      );
      addTearDown(app.close);
      await app.store.saveSetting(
        mqttServersSetting,
        jsonEncode([_shares.toJson()]),
      );
      app.container.listen(mqttBridgeProvider, (_, _) {});
      await pump();
      expect(broker.dials, isEmpty);
    });

    test('the one server of earlier versions goes on as it was', () async {
      await open(
        _shares,
        earlier:
            '{"enabled":true,"host":"mqtt.example.org","port":1883,'
            '"tls":false,"username":"sam","topic":"mesh/{radio}/rx"}',
      );
      final dial = broker.dials.single;
      expect(dial.server.host, 'mqtt.example.org');
      expect(dial.server.port, 1883);
      expect(dial.server.tls, isFalse);
      expect(dial.username, 'sam');
      expect(dial.will, isNull);
      expect(broker.sent, isEmpty);
    });

    test('a post from others is kept apart and reaches nothing else', () async {
      await open(
        MqttServer.fromJson({
          'id': 'main',
          'enabled': true,
          'host': 'mqtt.example.org',
          'listen': true,
        })!,
      );
      final sent = app.link.sent.length;
      broker.tell('cd' * 32, _post(7));
      await pump();
      expect(app.container.read(mqttFeedProvider), hasLength(1));
      app.disconnect(); // saves at once
      await pump();
      await pump();
      final provider = internetPostsProvider(app.radioKey);
      app.container.listen(provider, (_, _) {});
      await pump();
      final posts = app.container.read(provider).value!;
      expect(posts.single.body, 'number 7');
      expect(posts.single.sender, 'Sam');
      expect(app.link.sent, hasLength(sent), reason: 'nothing to the radio');
      expect(await app.store.watchUnreadCounts(app.radioKey).first, isEmpty);
      expect(app.notifier.shown, isEmpty);
    });
  });

  test('a packet becomes JSON with its route, type and hops', () {
    final rx = RxLog(
      snr: 5.25,
      rssi: -97,
      packet: [(5 << 2) | 1, 2, 0xAA, 0xBB, 0x11, 0x22, 0x33],
    );
    final j = jsonDecode(
      packetJson(rx, radioKey: 'ff', at: DateTime.utc(2026, 11, 12)),
    ) as Map<String, Object?>;
    expect(j['observer'], 'ff');
    expect(j['snr'], 5.25);
    expect(j['rssi'], -97);
    expect(j['raw'], startsWith('1502aabb'));
    expect(j['route'], 'flood');
    expect(j['type'], 'groupText');
    expect(j['hops'], ['aa', 'bb']);
    expect(j['time'], '2026-11-12T00:00:00.000Z');
  });
}
