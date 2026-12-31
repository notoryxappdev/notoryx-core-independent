// The MQTT servers as they are kept: what is safe by default, which
// addresses may go without encryption, and where the secrets are.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/mqtt_servers.dart';
import 'package:notoryx_core/app/repeater_logins.dart' show loginVaultProvider;
import 'package:notoryx_core/data/data.dart';

import '../support/memory_login_vault.dart';

const _earlier =
    '{"enabled":true,"host":"mqtt.example.org","port":1883,"tls":false,'
    '"username":"sam","topic":"mesh/{radio}/rx"}';

const _good = MqttServer(
  id: 'main',
  host: 'mqtt.example.org',
  region: 'XYZ',
  share: true,
);

void main() {
  test('a new server is off, encrypted and shares nothing', () {
    const s = MqttServer(id: 'x');
    expect(s.tls, isTrue);
    expect(s.port, 8883);
    for (final on in [
      s.enabled,
      s.share,
      s.shareDirect,
      s.shareOwn,
      s.listen,
      s.clearTextOk,
    ]) {
      expect(on, isFalse);
    }
    final odd = MqttServer.fromJson({'id': 'x', 'share': 'yes', 'tls': 3})!;
    expect(odd, s);
    expect(MqttServer.fromJson({'host': 'x'}), isNull);
    expect(MqttServer.fromJson('junk'), isNull);
  });

  test('a server survives saving', () {
    final all = MqttServer.fromJson({
      ..._good.toJson(),
      'signIn': 'token',
      'ownTopic': 'a/{radio}',
      'separateKey': true,
      'listen': true,
    })!;
    expect(MqttServer.fromJson(all.toJson()), all);
    expect(all.listens, isFalse, reason: 'not with the earlier topic');
  });

  test('listening isn’t offered over a WebSocket', () {
    MqttServer listening({required bool webSocket}) => MqttServer.fromJson({
      ..._good.toJson(),
      'listen': true,
      'webSocket': webSocket,
    })!;
    expect(listening(webSocket: false).listens, isTrue);
    expect(listening(webSocket: true).listens, isFalse);
  });

  test('local addresses, and nothing else', () {
    for (final host in [
      'localhost',
      'broker.local',
      '127.0.0.1',
      '10.1.2.3',
      '172.16.0.1',
      '172.31.255.254',
      '192.168.1.2',
      '169.254.7.7',
      '::1',
      '[fe80::1]',
      'fd12::1',
      '::ffff:192.168.1.2',
    ]) {
      expect(isLocalHost(host), isTrue, reason: host);
    }
    for (final host in [
      'mqtt.example.org',
      'local',
      '.local',
      'broker.local.example.org',
      '172.15.0.1',
      '172.32.0.1',
      '192.169.0.1',
      '8.8.8.8',
      '2001:db8::1',
      '::ffff:8.8.8.8',
      '0.0.0.0',
    ]) {
      expect(isLocalHost(host), isFalse, reason: host);
    }
  });

  test('settings that can’t work or aren’t agreed to are named', () {
    MqttServer change(Map<String, Object?> change) =>
        MqttServer.fromJson({..._good.toJson(), ...change})!;
    expect(mqttFaults(_good), isEmpty);
    for (final (what, fault) in [
      ({'host': ''}, MqttFault.host),
      ({'host': 'https://mqtt.example.org'}, MqttFault.host),
      ({'host': 'mqtt.example.org:1883'}, MqttFault.host),
      ({'port': 0}, MqttFault.port),
      ({'port': 65536}, MqttFault.port),
      ({'region': ''}, MqttFault.region),
      ({'region': 'a/b'}, MqttFault.region),
      ({'prefix': 'a/#'}, MqttFault.prefix),
      ({'prefix': '/a'}, MqttFault.prefix),
      ({'ownTopic': 'a/+'}, MqttFault.topic),
      ({'webSocket': true, 'path': 'mqtt'}, MqttFault.path),
      ({'signIn': 'password'}, MqttFault.username),
      ({'tls': false}, MqttFault.clearText),
      ({'tls': false, 'clearTextOk': true}, MqttFault.clearText),
      ({'tls': false, 'host': '172.20.0.5'}, MqttFault.clearTextNotAgreed),
    ]) {
      expect(mqttFaults(change(what)), {fault}, reason: '$what');
    }
    expect(
      mqttFaults(
        change({'tls': false, 'host': '172.20.0.5', 'clearTextOk': true}),
      ),
      isEmpty,
    );
    expect(mqttFaults(change({'region': '', 'share': false})), isEmpty);
  });

  test('the one server of earlier versions is carried over unchanged', () {
    final s = readMqttServers(earlier: _earlier).single;
    expect(s.id, mqttMainId);
    expect(s.enabled, isTrue);
    expect((s.host, s.port, s.tls), ('mqtt.example.org', 1883, false));
    expect(s.ownTopic, 'mesh/{radio}/rx');
    expect((s.share, s.shareDirect, s.shareOwn), (true, true, true));
    expect(s.listens, isFalse);
    expect(mqttFaults(s), isEmpty);
    expect(readMqttServers(earlier: '{"host":""}'), isEmpty);
    expect(readMqttServers(earlier: 'junk'), isEmpty);
    // Once there is a list, it counts, also when it is empty.
    expect(readMqttServers(servers: '[]', earlier: _earlier), isEmpty);
  });

  group('kept on the phone', () {
    late MeshDatabase db;
    late MeshStore store;
    late MemoryLoginVault vault;
    late ProviderContainer container;
    late MqttServerEditor editor;

    setUp(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      vault = MemoryLoginVault();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          loginVaultProvider.overrideWithValue(vault),
        ],
      );
      editor = container.read(mqttServerEditorProvider);
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
    });

    Future<List<MqttServer>> read() async =>
        readMqttServers(servers: await store.setting(mqttServersSetting));

    test('the password is only in secure storage', () async {
      expect(await editor.save(_good, password: 'tree-frog'), isTrue);
      expect(await store.setting(mqttServersSetting), isNot(contains('frog')));
      expect(vault.entries.keys, ['notoryx_mqtt_password']);
      expect(await editor.password(_good), 'tree-frog');
      // Left alone when not given, taken away when emptied.
      await editor.save(_good);
      expect(await editor.password(_good), 'tree-frog');
      expect(await editor.passwordTarget('main'), mqttTarget(_good));
      await editor.save(_good, password: '');
      expect(vault.entries, isEmpty);
    });

    test('a password is only for the server it was entered for', () async {
      final others = [
        for (final change in [
          {'host': 'other.example.org'},
          {'port': 8884},
          {'username': 'mia'},
        ])
          MqttServer.fromJson({..._good.toJson(), ...change})!,
      ];
      await editor.save(_good, password: 'tree-frog');
      for (final other in others) {
        expect(await editor.password(other), isNull);
      }
      // Changing where it goes takes it away, unless entered again.
      await editor.save(others.first);
      expect(vault.entries, isEmpty);
      await editor.save(others.first, password: 'tree-frog');
      expect(await editor.password(others.first), 'tree-frog');
    });

    test('a password from an earlier version is for that one server', () async {
      vault.entries['notoryx_mqtt_password'] = 'tree-frog';
      await store.saveSetting(mqttSetting, _earlier);
      final server = readMqttServers(earlier: _earlier).single;
      expect(await editor.password(server), 'tree-frog');
      expect(await editor.password(_good), isNull);
      expect(await editor.passwordTarget('main'), mqttTarget(server));

      // Without that server nothing says what it is for.
      vault.entries['notoryx_mqtt_password'] = 'tree-frog';
      await store.removeSetting(mqttSetting);
      expect(await editor.password(server), isNull);
      expect(vault.entries, isEmpty);
    });

    test('another key means another client ID', () async {
      await editor.save(_good);
      final first = (await read()).single.clientId;
      await editor.save(
        MqttServer.fromJson({..._good.toJson(), 'name': 'Cabin'})!,
      );
      expect((await read()).single.clientId, first);
      await editor.save(
        MqttServer.fromJson({..._good.toJson(), 'separateKey': true})!,
      );
      final second = (await read()).single.clientId;
      expect(second, isNot(first));
      expect(second, startsWith('notoryx-'));
      await editor.save(_good);
      expect((await read()).single.clientId, isNot(anyOf(first, second)));
    });

    test('without secure storage it says so and keeps the rest', () async {
      vault.broken = true;
      expect(await editor.save(_good, password: 'tree-frog'), isFalse);
      expect(await read(), hasLength(1));
      await expectLater(editor.keySeed('main'), throwsA(anything));
    });

    test('a separate key is made once', () async {
      final seed = await editor.keySeed('main');
      expect(seed, hasLength(32));
      expect(await editor.keySeed('main'), seed);
      expect(await editor.keySeed('other'), isNot(seed));
    });

    test('at most five', () async {
      for (var i = 0; i < 7; i++) {
        await editor.save(
          MqttServer(
            id: MqttServerEditor.newId(await read()),
            host: 'h$i.example.org',
          ),
        );
      }
      final all = await read();
      expect(all, hasLength(mqttMaxServers));
      expect(all.first.id, mqttMainId);
      expect({for (final s in all) s.id}, hasLength(mqttMaxServers));
      expect({for (final s in all) s.clientId}, hasLength(mqttMaxServers));
    });

    test(
      'switching the earlier server off and on keeps it as it was',
      () async {
        await store.saveSetting(mqttSetting, _earlier);
        await editor.setEnabled('main', on: false);
        expect(await store.setting(mqttSetting), isNull);
        await editor.setEnabled('main', on: true);
        final s = (await read()).single;
        expect(s.carriedOver, isTrue);
        expect(s.ownTopic, 'mesh/{radio}/rx');
        expect((s.host, s.port, s.enabled), ('mqtt.example.org', 1883, true));
        // Saving its settings brings the newer rules.
        await editor.save(s);
        expect(
          mqttFaults((await read()).single),
          contains(MqttFault.clearText),
        );
      },
    );

    test('removing one takes its secrets and waiting packets along', () async {
      await editor.save(_good, password: 'tree-frog');
      await editor.keySeed('main');
      await store.saveSetting(
        '${MqttServerEditor.waitingPrefix('main')}k',
        '[]',
      );
      await store.saveSetting('${MqttServerEditor.waitingPrefix('b')}k', '[]');
      await editor.remove('main');
      expect(await read(), isEmpty);
      expect(vault.entries, isEmpty);
      expect(await store.setting('mqttwait:main:k'), isNull);
      expect(await store.setting('mqttwait:b:k'), isNotNull);
    });
  });
}
