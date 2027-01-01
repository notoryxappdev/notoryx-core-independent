// Pins kept by slot, as older versions did, and what becomes of them.
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/backup_service.dart';
import 'package:notoryx_core/app/chat_order.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/inbox.dart';
import 'package:notoryx_core/app/reply_links.dart';
import 'package:notoryx_core/data/backup.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

const radio = 'aa';

ChannelInfo slot(int index, int fill) => ChannelInfo(
  index: index,
  name: '#s$index',
  secret: Uint8List(16)..fillRange(0, 16, fill),
);

Future<void> addRadio(MeshDatabase db) => db
    .into(db.radios)
    .insert(
      RadiosCompanion.insert(
        publicKey: radio,
        name: 'Ridge',
        lastConnectedAt: 1,
      ),
    );

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MeshStore store;
  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    return addRadio(db);
  });
  tearDown(() => db.close());

  Future<Set<String>> pins([MeshStore? from]) async =>
      (await (from ?? store).watchSettingsWithPrefix('pin:$radio:').first).keys
          .toSet();

  test('a pin of an empty slot goes, and one for a person stays', () async {
    await store.saveChannels(radio, [slot(1, 1)]);
    for (final id in ['c:1', 'c:2', 'd:bb']) {
      await store.saveSetting('pin:$radio:$id', '1');
    }
    await movePins(store, radio);
    final channel = (await store.channels(radio)).single;
    expect(await pins(), {chatId('c:1', channel), 'd:bb'});
    await store.saveChannels(radio, [slot(1, 1), slot(2, 2)]);
    await movePins(store, radio);
    expect(await pins(), {chatId('c:1', channel), 'd:bb'});
  });

  test('they wait until the channels are known', () async {
    await store.saveSetting('pin:$radio:c:1', '1');
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container.listen(pinnedChatsProvider(radio), (_, _) {});
    expect(await container.read(pinnedChatsProvider(radio).future), {'c:1'});
    await store.saveChannels(radio, [slot(1, 1)]);
    await pumpEventQueue(times: 200);
    final channel = (await store.channels(radio)).single;
    expect(container.read(pinnedChatsProvider(radio)).value, {
      chatId('c:1', channel),
    });
  });

  test('restoring an older backup moves its pins at once', () async {
    final temp = await Directory.systemTemp.createTemp('nx_pins');
    addTearDown(() => temp.delete(recursive: true));
    final old = MeshDatabase.inMemory();
    final oldStore = MeshStore(old);
    await addRadio(old);
    await oldStore.saveChannels(radio, [slot(1, 1)]);
    await oldStore.saveSetting('pin:$radio:c:1', '1');
    await oldStore.saveSetting('chat_order:$radio', '["d:bb"]');
    await oldStore.saveSetting('chat_sort:$radio', 'own');
    await oldStore.saveSetting('reply_links', '{"5":3}');
    final backup = readPayload(
      await backupPayload(old, temp: temp, appVersion: '1', key: null),
      currentSchema: db.schemaVersion,
    );
    await old.close();

    await store.saveChannels(radio, [slot(1, 9)]);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        backupTempProvider.overrideWith((ref) async => temp),
      ],
    );
    addTearDown(container.dispose);
    container
      ..listen(pinnedChatsProvider(radio), (_, _) {})
      ..listen(chatOrderProvider(radio), (_, _) {})
      ..listen(chatSortProvider(radio), (_, _) {})
      ..listen(replyLinksProvider, (_, _) {});
    expect(await container.read(pinnedChatsProvider(radio).future), isEmpty);
    await container.read(backupServiceProvider).restore(backup);
    await pumpEventQueue(times: 200);
    final channel = (await store.channels(radio)).single;
    expect(container.read(pinnedChatsProvider(radio)).value, {
      chatId('c:1', channel),
    });
    expect(await pins(), {chatId('c:1', channel)});
    expect(container.read(chatOrderProvider(radio)).value, ['d:bb']);
    expect(container.read(chatSortProvider(radio)).value, ChatSort.own);
    expect(container.read(replyLinksProvider).value, {5: 3});
  });
}
