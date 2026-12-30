import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/mesh_photo.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';
import '../support/schema_rollback.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MeshStore store;
  late String radio;
  var now = DateTime.utc(2026, 12, 30, 9);

  setUp(() async {
    now = DateTime.utc(2026, 12, 30, 9);
    db = MeshDatabase.inMemory();
    store = MeshStore(db, clock: () => now);
    final self = decodeFrame(selfInfoFrame()) as SelfInfo;
    await store.rememberRadio(self);
    radio = self.publicKey.hex;
  });
  tearDown(() => db.close());

  Future<Message> receive(String text, int at, {MessageJudge? judge}) async =>
      (await store.saveIncoming(radio, channelPost(text, at), judge: judge))!;

  test('two radios each keep the same post, once', () async {
    final second =
        decodeFrame(selfInfoFrame()..fillRange(4, 36, 0xAB)) as SelfInfo;
    await store.rememberRadio(second);
    final other = second.publicKey.hex;
    expect(
      await store.saveIncoming(radio, channelPost('Ann: hi', 5)),
      isNotNull,
    );
    expect(
      await store.saveIncoming(other, channelPost('Ann: hi', 5)),
      isNotNull,
    );
    expect(await store.saveIncoming(radio, channelPost('Ann: hi', 5)), isNull);
    expect(await store.saveIncoming(other, channelPost('Ann: hi', 5)), isNull);
  });

  test(
    'a message stored before keys named their radio is not doubled',
    () async {
      final m = await receive('Ann: hi', 5);
      await db.customStatement(
        "UPDATE messages SET dedupe_key = 'c:0:5:Ann: hi' WHERE id = ?",
        [m.id],
      );
      expect(
        await store.saveIncoming(radio, channelPost('Ann: hi', 5)),
        isNull,
      );

      await store.deleteMessages([m.id]);
      expect(
        await store.saveIncoming(radio, channelPost('Ann: hi', 5)),
        isNull,
      );
    },
  );

  test('a deleted message stays gone and leaves none of its words', () async {
    final m = await receive('Ann: secret plan', 5);
    await store.deleteMessages([m.id]);
    expect(await store.message(m.id), isNull);
    expect(
      await store.saveIncoming(radio, channelPost('Ann: secret plan', 5)),
      isNull,
    );
    final kept = await db.customSelect('SELECT * FROM removed_messages').get();
    expect(kept, hasLength(1));
    expect('${kept.single.data}', isNot(contains('secret')));
    // The same words said again later are a new message.
    expect(
      await store.saveIncoming(radio, channelPost('Ann: secret plan', 6)),
      isNotNull,
    );
  });

  test('deleting your own message remembers nothing', () async {
    final id = await store.saveOutgoing(
      radio,
      thread: Threads.channel(0),
      body: 'mine',
      sentAt: 5,
    );
    await store.deleteMessages([id]);
    expect(await store.message(id), isNull);
    expect(
      await db.customSelect('SELECT * FROM removed_messages').get(),
      isEmpty,
    );
  });

  test('a deleted photo takes its pieces along', () async {
    final m = await receive('Ann: ${photoCaption(7)}', 5);
    expect(photoIdIn(m.body), 7);
    await store.savePhotoChunk(radio, 7, 0, 1, [1, 2]);
    await store.deleteMessages([m.id]);
    expect(await db.customSelect('SELECT * FROM photo_chunks').get(), isEmpty);
  });

  test('importing a Core backup again keeps deleted messages gone', () async {
    final messages = [
      (
        radioKey: radio,
        kind: MessageKind.channel,
        thread: Threads.channel(0),
        outgoing: false,
        body: 'old one',
        senderName: 'Ann',
        sentAt: 4,
        status: MessageStatus.received,
        pathLength: null,
        textType: 0,
        authorPrefix: null,
        region: null,
        dedupeKey: 'core:$radio:c:0:x',
      ),
    ];
    expect((await store.importCoreMessages(messages)).added, 1);
    final id = (await store.threadSnapshot(
      radio,
      Threads.channel(0),
    )).single.id;
    await store.deleteMessages([id]);
    expect((await store.importCoreMessages(messages)).added, 0);
  });

  group('unread', () {
    Future<int?> unread() async =>
        (await store.watchUnreadCounts(radio).first)[Threads.channel(0)];

    test('from a chosen message on', () async {
      await receive('Ann: one', 1);
      final two = await receive('Ann: two', 2);
      await receive('Ann: three', 3);
      await store.markRead(radio, Threads.channel(0));
      expect(await unread(), isNull);
      await store.markUnread(radio, Threads.channel(0), from: two.id);
      expect(await unread(), 2);
    });

    test('for a whole chat, from the newest someone else wrote', () async {
      await receive('Ann: one', 1);
      await receive('Ann: two', 2);
      await store.saveOutgoing(
        radio,
        thread: Threads.channel(0),
        body: 'mine',
        sentAt: 3,
      );
      await store.markRead(radio, Threads.channel(0));
      await store.markUnread(radio, Threads.channel(0));
      expect(await unread(), 1);
    });

    test('does nothing with nothing to read', () async {
      await store.markUnread(radio, Threads.channel(0));
      expect(await unread(), isNull);
    });

    test('keeps the chat’s alert choice', () async {
      await receive('Ann: one', 1);
      await store.setAlerts(radio, Threads.channel(0), ChatAlerts.none);
      await store.markUnread(radio, Threads.channel(0));
      expect(await store.alertsFor(radio, Threads.channel(0)), ChatAlerts.none);
    });
  });

  test('a chat alerts for everything, mentions only, or nothing', () async {
    final chat = Threads.channel(0);
    expect(await store.alertsFor(radio, chat), ChatAlerts.all);
    for (final level in [ChatAlerts.none, ChatAlerts.mentions]) {
      await store.setAlerts(radio, chat, level);
      expect(await store.alertsFor(radio, chat), level);
      expect(await store.watchAlerts(radio).first, {chat: level});
    }
    await store.setAlerts(radio, chat, ChatAlerts.all);
    expect(await store.watchAlerts(radio).first, isEmpty);
  });

  group('hidden posts', () {
    test('are stored with the reason, out of counts and previews', () async {
      await receive('Ann: hello', 1);
      final spam = await receive(
        'Bob: buy now',
        2,
        judge: (_) async => 'marked',
      );
      expect(spam.hiddenBy, 'marked');
      expect((await store.message(spam.id))!.hiddenBy, 'marked');
      final chat = Threads.channel(0);
      expect((await store.watchUnreadCounts(radio).first)[chat], 1);
      final latest = await store.watchConversations(radio).first;
      expect(latest.single.body, 'hello');
      expect(await store.searchMessages(radio, 'buy'), isEmpty);
      expect((await store.watchHidden(radio).first).single.id, spam.id);

      await store.setHiddenBy({spam.id: ''});
      expect(await store.watchHidden(radio).first, isEmpty);
      expect((await store.watchUnreadCounts(radio).first)[chat], 2);
    });

    test('a failing judge loses nothing', () async {
      await expectLater(
        store.saveIncoming(
          radio,
          channelPost('Ann: hi', 1),
          judge: (_) => throw StateError('broken'),
        ),
        throwsStateError,
      );
      // Not half stored either: the next delivery gets in.
      expect(
        await store.saveIncoming(radio, channelPost('Ann: hi', 1)),
        isNotNull,
      );
    });
  });

  group('waiting messages', () {
    Future<Message> write(String text) async => (await store.message(
      await store.saveWaiting(radio, thread: Threads.channel(0), body: text),
    ))!;

    test('go out with the time they are sent', () async {
      final m = await write('on my way');
      expect(m.status, MessageStatus.waiting);
      now = now.add(const Duration(hours: 2));
      final taken = (await store.takeWaiting(radio, m.id))!;
      expect(taken.status, MessageStatus.pending);
      expect(taken.sentAt, now.millisecondsSinceEpoch ~/ 1000);
      expect(await store.takeWaiting(radio, m.id), isNull);
    });

    test('keep their time once they may have gone out', () async {
      final m = await write('on my way');
      final first = (await store.takeWaiting(radio, m.id))!;
      await store.keepWaiting(m.id);
      now = now.add(const Duration(hours: 1));
      final second = (await store.takeWaiting(radio, m.id))!;
      expect(second.sentAt, first.sentAt);
      expect(second.attempts, 1);
    });

    test('belong to their radio', () async {
      final m = await write('on my way');
      expect(await store.takeWaiting('ab' * 32, m.id), isNull);
      expect(await store.waitingMessages('ab' * 32), isEmpty);
      expect((await store.waitingMessages(radio)).single.id, m.id);
    });

    test('held ones wait again as if just written', () async {
      final m = await write('on my way');
      await store.hold(m.id);
      expect(await store.waitingMessages(radio), isEmpty);
      now = now.add(const Duration(days: 3));
      await store.waitAgain(m.id);
      final again = (await store.watchWaiting(radio).first).single;
      expect(again.storedAt, now.millisecondsSinceEpoch);
      expect(again.sentAt, now.millisecondsSinceEpoch ~/ 1000);
    });

    test('one that may have gone out before keeps its time', () async {
      final m = await write('on my way');
      await store.takeWaiting(radio, m.id);
      await store.keepWaiting(m.id);
      await store.hold(m.id);
      now = now.add(const Duration(days: 3));
      await store.waitAgain(m.id);
      final again = (await store.watchWaiting(radio).first).single;
      expect(again.sentAt, m.sentAt, reason: 'or repeaters pass it on twice');
      expect(again.storedAt, now.millisecondsSinceEpoch);
    });

    test('a late ack counts for one put back to wait', () async {
      final m = await write('on my way');
      await store.markDeliveredById(m.id);
      expect((await store.message(m.id))!.status, MessageStatus.delivered);
    });
  });

  test('upgrading from version 15 keeps chats and muting', () async {
    final dir = await Directory.systemTemp.createTemp('notoryx_db');
    final file = File('${dir.path}/v15.sqlite');
    var old = MeshDatabase(NativeDatabase(file));
    var upgraded = MeshStore(old);
    await upgraded.rememberRadio(decodeFrame(selfInfoFrame()) as SelfInfo);
    await upgraded.saveIncoming(radio, channelPost('Ann: hi', 1));
    await upgraded.setAlerts(radio, Threads.channel(0), ChatAlerts.mentions);
    await rollBackTo(old, 15);
    await old.close();

    old = MeshDatabase(NativeDatabase(file));
    upgraded = MeshStore(old);
    final chat = Threads.channel(0);
    final m = (await upgraded.threadSnapshot(radio, chat)).single;
    expect((m.body, m.hiddenBy), ('hi', null));
    expect(await upgraded.alertsFor(radio, chat), ChatAlerts.mentions);
    await upgraded.saveBookmark(m, title: 'Public', author: 'Ann');
    await upgraded.deleteMessages([m.id]);
    expect(await upgraded.watchBookmarks(radio).first, hasLength(1));
    await old.close();
    await dir.delete(recursive: true);
  });

  test('a bookmark is one copy that outlives its message', () async {
    final m = await receive('Ann: water at the bridge', 5);
    await store.saveBookmark(m, title: 'Public', author: 'Ann');
    await store.saveBookmark(m, title: 'Public', author: 'Ann');
    await store.deleteMessages([m.id]);
    final kept = (await store.watchBookmarks(radio).first).single;
    expect((kept.body, kept.author), ('water at the bridge', 'Ann'));
    await store.removeBookmark(kept.id);
    expect(await store.watchBookmarks(radio).first, isEmpty);
  });

  test('a removed bookmark goes back where it was', () async {
    final messages = [
      for (var i = 0; i < 3; i++) await receive('Ann: note $i', i),
    ];
    Future<void> save(Message m) =>
        store.saveBookmark(m, title: 'Public', author: 'Ann');
    for (final m in messages) {
      await save(m);
    }
    final before = await store.watchBookmarks(radio).first;
    await store.removeBookmark(before[1].id);
    expect(await store.watchBookmarks(radio).first, hasLength(2));
    await store.restoreBookmark(before[1]);
    expect(await store.watchBookmarks(radio).first, before);

    // Saved again before it was put back: still one.
    await store.removeBookmark(before[1].id);
    await save(messages[1]);
    await store.restoreBookmark(before[1]);
    expect(await store.watchBookmarks(radio).first, hasLength(3));
  });
}
