import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/message_paths.dart';
import 'package:notoryx_core/app/mqtt_packets.dart';
import 'package:notoryx_core/app/network_stats_share.dart' show readHeard;
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/mesh_packets.dart';

void main() {
  final secret = List.generate(16, (i) => i + 1);
  final other = List.filled(16, 9);
  Channel channel(int slot, List<int> key) => Channel(
    radioKey: 'r',
    slot: slot,
    name: '#trail',
    secret: Uint8List.fromList(key),
  );
  final channels = [channel(0, other), channel(2, secret)];
  const at = 1700000000;

  test('a heard post is matched to its message by time and sender', () {
    final found = pathInPacket(
      postPacket('Sam: at the hut', secret: secret, at: at, path: [0xA1, 0xB2]),
      channels,
    )!;
    expect(found.hops, ['a1', 'b2']);
    expect(found.key, messagePathKey(2, at, 'Sam'));
    Message message({required bool outgoing, String? sender}) => Message(
      id: 1,
      radioKey: 'r',
      kind: MessageKind.channel,
      thread: Threads.channel(2),
      outgoing: outgoing,
      body: 'at the hut',
      senderName: sender,
      sentAt: at,
      storedAt: 0,
      status: MessageStatus.received,
      attempts: 0,
      textType: 0,
    );
    expect(
      keyOfMessage(message(outgoing: false, sender: 'Sam'), radioName: 'Me'),
      found.key,
    );
    expect(
      keyOfMessage(message(outgoing: true), radioName: 'Sam'),
      found.key,
      reason: 'your own posts, repeated back to you',
    );
  });

  test('posts on channels you lack, and other packets, are left alone', () {
    final post = postPacket('Sam: hi', secret: secret, at: at);
    expect(pathInPacket(post, [channel(0, other)]), isNull);
    expect(pathInPacket(signedAdvert('Barn').packet, channels), isNull);
    expect(pathInPacket(Uint8List(3), channels), isNull);
    // Text without a sender in front can't be matched to a message.
    expect(
      pathInPacket(postPacket('hello', secret: secret, at: at), channels),
      isNull,
    );
  });

  test('a post is only opened with a check that fits', () {
    final post = postPacket('Sam: hi', secret: secret, at: at);
    expect(pathInPacket(post, channels), isNotNull);
    post[3] ^= 1; // the first byte of the check
    expect(pathInPacket(post, channels), isNull);
  });

  test('one packet has one ID however it came', () {
    final near = pathInPacket(
      postPacket('Sam: hi', secret: secret, at: at),
      channels,
    )!;
    final far = pathInPacket(
      postPacket('Sam: hi', secret: secret, at: at, path: [1, 2]),
      channels,
    )!;
    final next = pathInPacket(
      postPacket('Sam: hi', secret: secret, at: at + 1),
      channels,
    )!;
    expect(near.id, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(far.id, near.id);
    expect(next.id, isNot(near.id));
    // The same as the app gives a server it shares packets with.
    final raw = postPacket('Sam: hi', secret: secret, at: at);
    expect(near.id, mqttPacketHash(raw, readHeard(raw)!).toLowerCase());
  });

  test('your words are found after any name, also compressed', () {
    expect(heardSays('Sam: at the hut', 'at the hut'), isTrue);
    expect(heardSays('Sam: base: at the hut', 'at the hut'), isTrue);
    expect(heardSays('Sam: ${smazWrap('at the hut')}', 'at the hut'), isTrue);
    expect(heardSays('Sam: at the hut now', 'at the hut'), isFalse);
    expect(heardSays('at the hut', 'at the hut'), isFalse);
  });

  test('having listened never takes the place of an area', () {
    const area = MessageCopies(after: AfterSending.area);
    const listened = MessageCopies(after: AfterSending.listened);
    expect(area.plus(listened).after, AfterSending.area);
    expect(listened.plus(area).after, AfterSending.area);
    expect(area.plus(const MessageCopies()).after, AfterSending.area);
  });

  test('copies add up and are read back, old notes too', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    const id = '00112233aabbccdd';
    for (var i = 0; i < maxPathsPerMessage + 3; i++) {
      await saveMessageCopies(store, 'r', {
        'mine': MessageCopies(
          ways: [
            (hops: ['$i'], snr: 1, count: 1),
          ],
          relayed: 1,
          packetId: id,
        ),
      });
    }
    await saveMessageCopies(store, 'r', {
      'mine': const MessageCopies(after: AfterSending.listened),
    });
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container.listen(messageCopiesProvider('r'), (_, _) {});
    final mine = (await container.read(messageCopiesProvider('r').future))
        .values
        .single;
    expect(mine.ways, hasLength(maxPathsPerMessage));
    expect(mine.relayed, maxPathsPerMessage + 3);
    expect((mine.packetId, mine.after), (id, AfterSending.listened));

    await store.saveSetting(
      'message_paths:r2',
      '{"old":[["a1",2.0,3],["",7.0,1]],"bad":[["a1",1.0,1],{"id":"x","n":"y"}]}',
    );
    container.listen(messageCopiesProvider('r2'), (_, _) {});
    final old = await container.read(messageCopiesProvider('r2').future);
    expect(old['old']!.relayed, 3);
    expect(old['bad']!.packetId, isNull);
    expect(old['bad']!.relayed, 1);
  });

  test('the same way counts up and keeps the best signal', () {
    var paths = addPath(const [], ['a1'], -4);
    paths = addPath(paths, ['b2', 'a1'], 1);
    paths = addPath(paths, ['a1'], 3);
    paths = addPath(paths, ['a1'], -9);
    expect(paths.first, (hops: paths.first.hops, snr: 3.0, count: 3));
    expect(paths, hasLength(2));
    for (var i = 0; i < 30; i++) {
      paths = addPath(paths, ['$i'], 0);
    }
    expect(paths, hasLength(maxPathsPerMessage));
  });

  test('saved paths add up, and the oldest messages make room', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    List<MessagePath> one(double snr) => [
      (hops: ['a1'], snr: snr, count: 1),
    ];
    await saveMessagePaths(store, 'r', {
      'first': one(1),
      'direct': [(hops: const [], snr: 7, count: 1)],
    });
    await saveMessagePaths(store, 'r', {'first': one(2)});
    expect(
      await store.setting('message_paths:r'),
      '{"first":[["a1",2.0,2]],"direct":[["",7.0,1]]}',
    );
    await saveMessagePaths(store, 'r', {
      for (var i = 0; i < maxMessagesWithPaths; i++) '$i': one(0),
    });
    final raw = (await store.setting('message_paths:r'))!;
    expect(raw, isNot(contains('first')));
    expect('[["a1"'.allMatches(raw), hasLength(maxMessagesWithPaths));
    // Damaged storage starts again instead of failing for ever.
    await store.saveSetting('message_paths:r', '{');
    await saveMessagePaths(store, 'r', {'x': one(0)});
    expect(await store.setting('message_paths:r'), startsWith('{"x"'));
  });
}
