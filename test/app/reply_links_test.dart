import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/reply_links.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MeshStore store;
  late String radioKey;

  setUp(() async {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    final self = decodeFrame(selfInfoFrame(name: 'Base')) as SelfInfo;
    await store.rememberRadio(self);
    radioKey = self.publicKey.hex;
  });
  tearDown(() => db.close());

  Future<int> say(String body, {int? replyTo, String thread = 'c:1'}) =>
      store.saveWaiting(radioKey, thread: thread, body: body, replyTo: replyTo);

  test('what a reply answers is kept, and outlives the original', () async {
    final first = await say('first');
    await say('second');
    final reply = await say('@[Base] yes', replyTo: first);
    expect(await store.watchReplyLinks().first, {reply: first});
    await store.deleteMessages([first]);
    expect(await store.watchReplyLinks().first, {reply: first});
  });

  test('only the newest thousand are kept', () async {
    final first = await say('first');
    await db.transaction(() async {
      for (var i = 0; i < 1002; i++) {
        await say('@[Base] $i', replyTo: first);
      }
    });
    final kept = await store.watchReplyLinks().first;
    expect(kept, hasLength(1000));
    expect(kept.keys, isNot(contains(first + 1)));
    expect(kept.keys, contains(first + 1002));
  });

  test('how far back a message is, in its own chat', () async {
    final first = await say('first');
    await say('elsewhere', thread: 'c:2');
    await say('second');
    expect(await store.countSince(radioKey, 'c:1', first), 2);
    expect(await store.countSince(radioKey, 'c:2', first), 0);
    expect(await store.countSince(radioKey, 'c:1', 999), 0);
  });

  test('only what is not loaded is looked up', () async {
    final first = await say('first');
    final second = await say('second');
    final a = await say('@[Base] a', replyTo: first);
    final b = await say('@[Base] b', replyTo: second);
    final all = await store.threadSnapshot(radioKey, 'c:1');
    final links = {a: first, b: second};
    expect(missingOriginals(all, links), '');
    expect(missingOriginals(all.skip(1).toList(), links), '$first');
    expect(missingOriginals(all.skip(2).toList(), links), '$first,$second');
  });
}
