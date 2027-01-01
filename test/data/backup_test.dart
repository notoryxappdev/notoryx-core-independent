import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/backup_service.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/mqtt_servers.dart';
import 'package:notoryx_core/app/repeater_logins.dart' show loginVaultProvider;
import 'package:notoryx_core/app/secret_cleanup.dart';
import 'package:notoryx_core/data/backup.dart';
import 'package:notoryx_core/data/backup_crypto.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/memory_login_vault.dart';
import '../support/radio_frames.dart';
import '../support/schema_rollback.dart';

class _NotConnected extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('nx_backup'));
  tearDown(() => temp.delete(recursive: true));

  group('sealing', () {
    test('opens with the right password only', () {
      final sealed = sealBackup(
        [1, 2, 3, 4],
        'correct horse',
        iterations: 1000,
      );
      expect(String.fromCharCodes(sealed.sublist(0, 8)), 'NOTORYXB');
      expect(openBackup(sealed, 'correct horse'), [1, 2, 3, 4]);
      expect(
        () => openBackup(sealed, 'wrong horse'),
        throwsA(isA<BackupException>()),
      );
    });

    test('a changed header or body fails', () {
      final sealed = sealBackup(
        List.filled(64, 7),
        'pw123456',
        iterations: 1000,
      );
      final header = Uint8List.fromList(sealed)..[20] ^= 1;
      final body = Uint8List.fromList(sealed)..[sealed.length - 1] ^= 1;
      expect(
        () => openBackup(header, 'pw123456'),
        throwsA(isA<BackupException>()),
      );
      expect(
        () => openBackup(body, 'pw123456'),
        throwsA(isA<BackupException>()),
      );
    });

    test('other files are refused', () {
      expect(
        () => openBackup(List.filled(100, 0), 'x'),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'message',
            contains('isn’t a NOTORYX backup'),
          ),
        ),
      );
    });

    test('the same input seals differently each time', () {
      final a = sealBackup([1], 'pw', iterations: 1000);
      final b = sealBackup([1], 'pw', iterations: 1000);
      expect(a, isNot(b));
    });
  });

  group('database', () {
    final self = decodeFrame(selfInfoFrame()) as SelfInfo;

    Future<MeshStore> seed(MeshDatabase db, String text) async {
      final store = MeshStore(db);
      await store.rememberRadio(self);
      final key = self.publicKey.hex;
      await store.saveOutgoing(
        key,
        thread: 'c:1',
        body: text,
        sentAt: 1700000000,
      );
      await store.saveSetting('quick_messages', '["$text"]');
      await store.saveTelemetry(key, key, [1, 116, 1, 0x96]);
      return store;
    }

    test('restore replaces everything with the backup', () async {
      final source = MeshDatabase.inMemory();
      await seed(source, 'from the old phone');
      final payload = await backupPayload(
        source,
        temp: temp,
        appVersion: '0.1.0-test.16',
      );
      await source.close();

      final target = MeshDatabase.inMemory();
      final store = await seed(target, 'on the new phone');
      final read = readPayload(payload, currentSchema: target.schemaVersion);
      expect(read.info.appVersion, '0.1.0-test.16');
      expect(read.info.schemaVersion, target.schemaVersion);

      final watching = store.watchThread(self.publicKey.hex, 'c:1');
      final summary = await restoreDatabase(target, read.sqlite, temp: temp);
      expect(summary, (radios: 1, messages: 1, contacts: 0));

      final messages = await watching.first;
      expect(messages.single.body, 'from the old phone');
      expect(await store.setting('quick_messages'), '["from the old phone"]');
      final key = self.publicKey.hex;
      expect(await store.watchTelemetry(key, key).first, hasLength(1));
      await target.close();
    });

    test('packets waiting for a server stay behind', () async {
      final source = MeshDatabase.inMemory();
      await MeshStore(source).saveSetting('mqttwait:main:ab', '[["AA==",1]]');
      await MeshStore(source).saveSetting('mqtt_servers', '[]');
      final payload = await backupPayload(source, temp: temp, appVersion: '1');
      await source.close();
      final target = MeshDatabase.inMemory();
      final read = readPayload(payload, currentSchema: target.schemaVersion);
      await restoreDatabase(target, read.sqlite, temp: temp);
      final store = MeshStore(target);
      expect(await store.setting('mqttwait:main:ab'), isNull);
      expect(await store.setting('mqtt_servers'), '[]');
      await target.close();
    });

    test('a password never goes to the server a backup brings', () async {
      String server(String host) =>
          '{"enabled":true,"host":"$host","username":"sam","topic":"a"}';
      final source = MeshDatabase.inMemory();
      await MeshStore(source)
          .saveSetting(mqttSetting, server('other.example.org'));
      final payload = await backupPayload(source, temp: temp, appVersion: '1');
      await source.close();

      final target = MeshDatabase.inMemory();
      final store = MeshStore(target);
      await store.saveSetting(mqttSetting, server('mqtt.example.org'));
      // As an earlier version kept it: alone, not saying what it is for.
      final vault = MemoryLoginVault()
        ..entries['notoryx_mqtt_password'] = 'tree-frog';
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(target),
          loginVaultProvider.overrideWithValue(vault),
          backupTempProvider.overrideWith((_) async => temp),
          connectionProvider.overrideWith(_NotConnected.new),
        ],
      );
      await container
          .read(backupServiceProvider)
          .restore(readPayload(payload, currentSchema: target.schemaVersion));
      final restored = readMqttServers(
        earlier: await store.setting(mqttSetting),
      ).single;
      expect(restored.host, 'other.example.org');
      final editor = container.read(mqttServerEditorProvider);
      expect(await editor.password(restored), isNull);
      container.dispose();
      await target.close();
    });

    test('a restored password is taken out, whatever was done here', () async {
      final key = self.publicKey.hex;
      final source = MeshDatabase.inMemory();
      final old = await seed(source, 'x');
      await old.saveOutgoing(
        key,
        thread: 'd:${'02' * 32}',
        body: 'password hunter2',
        sentAt: 1,
        textType: TextType.cliData.value,
      );
      // It says it was cleaned. It isn't taken at its word.
      await old.saveSetting(secretsMaskedSetting, '1');
      final payload = await backupPayload(source, temp: temp, appVersion: '1');
      await source.close();

      final target = MeshDatabase.inMemory();
      final store = MeshStore(target);
      await store.maskStoredSecrets();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(target),
          loginVaultProvider.overrideWithValue(MemoryLoginVault()),
          backupTempProvider.overrideWith((_) async => temp),
          connectionProvider.overrideWith(_NotConnected.new),
        ],
      );
      // As at the start of the app.
      await container.read(secretCleanupProvider.future);
      await container
          .read(backupServiceProvider)
          .restore(readPayload(payload, currentSchema: target.schemaVersion));
      final said = [
        for (final m in await target.select(target.messages).get()) m.body,
      ];
      expect(said, ['x', 'password ••••••']);
      container.dispose();
      await target.close();
    });

    test('a restore waits for work on the same lines', () async {
      final source = MeshDatabase.inMemory();
      await seed(source, 'from the old phone');
      final payload = await backupPayload(source, temp: temp, appVersion: '1');
      await source.close();
      final target = MeshDatabase.inMemory();
      final read = readPayload(payload, currentSchema: target.schemaVersion);
      final gate = Completer<void>();
      final work = target.alone(() => gate.future);
      var restored = false;
      final restore = restoreDatabase(
        target,
        read.sqlite,
        temp: temp,
      ).then((_) => restored = true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(restored, isFalse);
      gate.complete();
      await work;
      await restore;
      expect(restored, isTrue);
      await target.close();
    });

    test('a restored waiting message asks before it goes', () async {
      final source = MeshDatabase.inMemory();
      final old = await seed(source, 'x');
      final key = self.publicKey.hex;
      final id = await old.saveWaiting(key, thread: 'c:1', body: 'on my way');
      final payload = await backupPayload(
        source,
        temp: temp,
        appVersion: '0.1.0-test.59',
      );
      await source.close();

      final target = MeshDatabase.inMemory();
      final read = readPayload(payload, currentSchema: target.schemaVersion);
      await restoreDatabase(target, read.sqlite, temp: temp);
      final store = MeshStore(target);
      expect((await store.message(id))!.status, MessageStatus.held);
      expect(await store.waitingMessages(key), isEmpty);
      await target.close();
    });

    test('a backup from an older schema is upgraded on restore', () async {
      final file = File('${temp.path}/old.sqlite');
      final old = MeshDatabase(NativeDatabase(file));
      await seed(old, 'from version 6');
      await rollBackTo(old, 6);
      await old.close();
      // A version 6 database, as an old backup would hold.
      final sqlite = await file.readAsBytes();

      final target = MeshDatabase.inMemory();
      await restoreDatabase(target, sqlite, temp: temp);
      final store = MeshStore(target);
      final messages = await store.watchThread(self.publicKey.hex, 'c:1').first;
      expect(messages.single.body, 'from version 6');
      // Tables added after version 6 exist and are empty.
      expect(await store.watchRadioStats(self.publicKey.hex).first, isEmpty);
      await target.close();
    });

    test('a backup from a newer schema is refused', () async {
      final db = MeshDatabase.inMemory();
      final payload = await backupPayload(db, temp: temp, appVersion: 'x');
      await db.close();
      expect(
        () => readPayload(payload, currentSchema: 1),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'message',
            contains('newer version'),
          ),
        ),
      );
    });

    test('a damaged payload is refused', () {
      expect(
        () => readPayload([0, 0, 0, 2, 123, 125, 1, 2, 3], currentSchema: 8),
        throwsA(isA<BackupException>()),
      );
    });
  });
}
