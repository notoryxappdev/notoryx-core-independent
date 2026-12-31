import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/chat_order.dart';
import 'package:notoryx_core/app/inbox.dart';
import 'package:notoryx_core/data/data.dart';

Uint8List _secret(int fill) => Uint8List(16)..fillRange(0, 16, fill);

Channel _channel(int slot, String name, int secret) => Channel(
  radioKey: 'r',
  slot: slot,
  name: name,
  secret: _secret(secret),
);

InboxEntry _chat(
  String name, {
  int? at,
  bool pinned = false,
  int unread = 0,
  Channel? channel,
}) => InboxEntry(
  thread: channel == null ? 'd:$name' : Threads.channel(channel.slot),
  title: name,
  channel: channel,
  pinned: pinned,
  unread: unread,
  latest: at == null
      ? null
      : Message(
          id: at,
          radioKey: 'r',
          kind: MessageKind.direct,
          thread: 'd:$name',
          outgoing: false,
          body: 'hi',
          sentAt: at,
          storedAt: at,
          status: MessageStatus.received,
          attempts: 1,
          textType: 0,
        ),
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  List<String> names(List<InboxEntry> l) => [for (final e in l) e.title];

  final chats = [
    _chat('Émile', at: 5),
    _chat('dora', at: 9),
    _chat('#alps', at: 1, unread: 1, channel: _channel(1, '#alps', 1)),
    _chat('Zed', at: 3, unread: 90),
    _chat('Pinned', at: 2, pinned: true),
  ];

  test('unread first goes by what is new, not by how much', () {
    expect(names(arrangeInbox(chats, sort: ChatSort.unread)), [
      'Pinned',
      'Zed',
      '#alps',
      'dora',
      'Émile',
    ]);
  });

  test('by name, without capitals, accents or the #', () {
    expect(names(arrangeInbox(chats, sort: ChatSort.name)), [
      'Pinned',
      '#alps',
      'dora',
      'Émile',
      'Zed',
    ]);
  });

  test('the own order, with new chats on top and pins above them', () {
    expect(
      names(
        arrangeInbox(
          chats,
          sort: ChatSort.own,
          own: [
            'd:Zed',
            chatId('c:1', _channel(1, '#alps', 1)),
            'd:Émile',
            'd:Pinned',
          ],
        ),
      ),
      ['Pinned', 'dora', 'Zed', '#alps', 'Émile'],
    );
  });

  test('a channel keeps its place in another slot', () {
    final before = _chat('#a', channel: _channel(1, '#a', 7));
    final after = _chat('#a', channel: _channel(5, '#a', 7));
    final other = _chat('#b', channel: _channel(1, '#b', 8));
    expect(before.id, after.id);
    expect(before.id, isNot(other.id));
  });

  test('chats that are gone keep their place among the others', () {
    expect(orderWith(['c', 'a', 'b'], ['x', 'a', 'y', 'b', 'z']), [
      'x',
      'c',
      'a',
      'y',
      'b',
      'z',
    ]);
    expect(orderWith(['a', 'a'], []), ['a']);
    expect(
      orderWith([for (var i = 0; i < 900; i++) '$i'], []),
      hasLength(chatOrderKept),
    );
  });

  test('a name is found without capitals, accents or the #', () {
    expect(nameMatches('São Paulo', 'sao'), isTrue);
    expect(nameMatches('#Trail', '#tr'), isTrue);
    expect(nameMatches('Trail', '#tr'), isTrue);
    expect(nameMatches('Trail', 'x'), isFalse);
    expect(nameMatches('Trail', ' '), isFalse);
    expect(nameMatches('#Trail', '#'), isFalse);
  });

  group('kept', () {
    late MeshDatabase db;
    late MeshStore store;
    setUp(() {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
    });
    tearDown(() => db.close());

    test('for each radio; the own order starts as the list is', () async {
      await setChatSort(store, 'r', ChatSort.own, now: ['a', 'b']);
      expect(await store.setting('chat_sort:r'), 'own');
      expect(await store.setting('chat_sort:q'), isNull);
      expect(await store.setting('chat_order:r'), '["a","b"]');
      await saveChatOrder(store, 'r', ['b', 'a']);
      await setChatSort(store, 'r', ChatSort.name, now: const []);
      await setChatSort(store, 'r', ChatSort.own, now: ['a', 'b']);
      expect(await store.setting('chat_order:r'), '["b","a"]');
    });
  });
}
