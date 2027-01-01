import 'dart:typed_data';

import 'package:drift/drift.dart' show InsertMode, driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/heard_limit.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

String _key(int n) => n.toRadixString(16).padLeft(12, '0').padRight(64, 'e');

/// The key of the radio most of this is about.
final _radio = 'ab' * 32;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MeshStore store;
  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
  });
  tearDown(() => db.close());

  Future<void> radio(String key) => db
      .into(db.radios)
      .insert(
        RadiosCompanion.insert(publicKey: key, name: key, lastConnectedAt: 0),
        mode: InsertMode.insertOrIgnore,
      );

  Future<void> hear(int count, {String? on}) async {
    final key = on ?? _radio;
    await radio(key);
    await db.batch(
      (b) => b.insertAll(db.discovered, [
        for (var i = 0; i < count; i++)
          DiscoveredData(
            radioKey: key,
            publicKey: _key(i),
            name: 'node $i',
            type: 2,
            lastAdvert: 0,
            heardAt: 1000 + i,
          ),
      ]),
    );
  }

  Future<Set<String>> names([String? radio]) async => {
    for (final d in await store.discoveredNow(radio ?? _radio)) d.name,
  };

  test('the ones not heard for longest go, on each radio by itself', () async {
    await hear(450);
    await hear(20, on: 'other');
    await store.trimDiscovered(keep: 30);
    expect(await names(), {for (var i = 420; i < 450; i++) 'node $i'});
    expect(await names('other'), hasLength(20));
  });

  test('anyone you have something to do with stays', () async {
    await hear(40);
    await store.saveWaiting(
      _radio,
      thread: Threads.direct(_key(1)),
      body: 'hi',
    );
    await store.saveSetting('some_group', '["${_key(2)}"]');
    // What the app worked out by itself is no reason to.
    await store.saveSetting(
      AnswerTimes.setting(_radio),
      '{"${_key(3)}|f":[3,900]}',
    );
    await store.trimDiscovered(keep: 10);
    final left = await names();
    expect(left, containsAll(['node 1', 'node 2']));
    expect(left, isNot(contains('node 3')));
    expect(left, hasLength(12));
  });

  test('a favourite stays', () async {
    await hear(40);
    await radio('another radio');
    await db
        .into(db.contacts)
        .insert(
          Contact(
            radioKey: 'another radio',
            publicKey: _key(4),
            name: 'node 4',
            type: 2,
            flags: 1,
            outPathLength: pathUnknown,
            outPath: Uint8List(64),
            lastAdvert: 0,
            lastModified: 0,
          ),
        );
    await store.trimDiscovered(keep: 10);
    expect(await names(), contains('node 4'));
  });

  test('whoever called for help on a channel stays', () async {
    await hear(40);
    for (final text in ['node 5: SOS', 'node 6: nice view']) {
      await store.saveIncoming(
        _radio,
        ChannelMessage(channel: 1, pathLength: 0, timestamp: 100, text: text),
      );
    }
    await store.trimDiscovered(keep: 10);
    expect(await names(), contains('node 5'));
    expect(await names(), isNot(contains('node 6')));
  });

  test('an import leaves them alone too', () async {
    await hear(40);
    await store.saveWaiting(
      _radio,
      thread: Threads.direct(_key(1)),
      body: 'hi',
    );
    await store.mergeDiscovered(_radio, const [], keep: 10);
    expect(await names(), contains('node 1'));
    expect(await names(), hasLength(11));
  });

  test('it happens now and then, not at the start', () {
    fakeAsync((async) {
      final store = _Counting();
      final container = ProviderContainer(
        overrides: [storeProvider.overrideWithValue(store)],
      );
      container.listen(heardLimitProvider, (_, _) {});
      async.elapse(const Duration(minutes: 1));
      expect(store.trims, 0);
      async.elapse(const Duration(minutes: 2));
      expect(store.trims, 1);
      async.elapse(const Duration(hours: 3));
      expect(store.trims, 4);
      container.dispose();
      async.elapse(const Duration(hours: 3));
      expect(store.trims, 4);
      expect(async.pendingTimers, isEmpty);
    });
  });
}

class _Counting implements MeshStore {
  int trims = 0;

  @override
  Future<void> trimDiscovered({required int keep}) async => trims++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
