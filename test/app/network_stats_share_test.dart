import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/network_stats_share.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:pointycastle/export.dart';

/// A header byte: payload kind and route (1 flood, 2 direct, 0 and 3 the
/// transport kinds).
int _header(PayloadKind kind, {int route = 1}) => (kind.value << 2) | route;

/// A flooded advert from the node whose key is 32 bytes of [seed].
Uint8List _advert(int seed, {int hops = 0}) => Uint8List.fromList([
  _header(PayloadKind.advert),
  hops,
  ...List.filled(hops, 0x3d),
  ...List.filled(32, seed),
  1,
  2,
]);

/// A flooded channel post, which doesn't name its sender in the clear.
Uint8List _post({int hops = 0}) => Uint8List.fromList([
  _header(PayloadKind.groupText),
  hops,
  ...List.filled(hops, 0x3d),
  0x9c,
  1,
  2,
]);

String _keyOf(int seed) =>
    List.filled(32, seed.toRadixString(16).padLeft(2, '0')).join();

String _idOf(int seed) => networkNodeHash(_keyOf(seed));

/// A channel post payload saying [text], under [secret].
Uint8List _channelPayload(String text, Uint8List secret) {
  final plain = Uint8List(48)..setAll(5, utf8.encode(text).take(43));
  final aes = AESEngine()..init(true, KeyParameter(secret));
  final out = Uint8List(3 + 48);
  for (var b = 0; b < 3; b++) {
    aes.processBlock(plain, b * 16, out, 3 + b * 16);
  }
  return out;
}

void main() {
  group('reading a heard packet', () {
    test('a flood carries the hops made so far', () {
      final p = readHeard(_post(hops: 2))!;
      expect(p.kind, PayloadKind.groupText);
      expect(p.hops, 2);
      expect(p.payload, [0x9c, 1, 2]);
      expect(readHeard(_post())!.hops, 0);
    });

    test('a transport flood has four extra bytes before the path', () {
      final p = readHeard(
        Uint8List.fromList([
          _header(PayloadKind.groupText, route: 0),
          9, 9, 9, 9, // transport codes
          3, 0xa1, 0xa2, 0xa3,
          0x9c, 1,
        ]),
      )!;
      expect(p.hops, 3);
      expect(p.payload, [0x9c, 1]);
    });

    test('hop IDs longer than a byte still count once each', () {
      // Top two bits 01: two bytes per hop. Low six bits: two hops.
      final p = readHeard(
        Uint8List.fromList([
          _header(PayloadKind.groupText),
          0x42,
          1,
          2,
          3,
          4,
          0x9c,
        ]),
      )!;
      expect(p.hops, 2);
      expect(p.payload, [0x9c]);
    });

    test('a direct route says nothing about hops made', () {
      for (final route in [2, 3]) {
        final p = readHeard(
          Uint8List.fromList([
            _header(PayloadKind.text, route: route),
            if (route == 3) ...[9, 9, 9, 9],
            2,
            0xa1,
            0xa2,
            7,
            8,
          ]),
        )!;
        expect(p.hops, isNull, reason: 'route $route');
        expect(p.payload, [7, 8]);
      }
    });

    test('an unknown path length gives no hops and no payload', () {
      final p = readHeard(
        Uint8List.fromList([_header(PayloadKind.advert), 0xFF, 1, 2, 3]),
      )!;
      expect(p.hops, isNull);
      expect(p.payload, isEmpty);
      expect(advertKeyOf(p), isNull);
    });

    test('short or cut-off packets are not read', () {
      expect(readHeard(Uint8List(0)), isNull);
      expect(readHeard(Uint8List.fromList([_header(PayloadKind.ack)])), isNull);
      expect(
        readHeard(Uint8List.fromList([_header(PayloadKind.ack), 5, 1, 2])),
        isNull,
        reason: 'the path runs past the end',
      );
      expect(
        readHeard(
          Uint8List.fromList([_header(PayloadKind.ack, route: 0), 1, 2, 3]),
        ),
        isNull,
        reason: 'no room for the transport bytes',
      );
    });

    test('an advert gives its sender\'s key, after any path', () {
      expect(advertKeyOf(readHeard(_advert(0xab))!), _keyOf(0xab));
      expect(advertKeyOf(readHeard(_advert(0xab, hops: 3))!), _keyOf(0xab));
      // Heard straight from the node on a direct route.
      final direct = Uint8List.fromList([
        _header(PayloadKind.advert, route: 2),
        0,
        ...List.filled(32, 0x07),
      ]);
      expect(advertKeyOf(readHeard(direct)!), _keyOf(0x07));
    });

    test('no key from other packets or a cut-off advert', () {
      expect(advertKeyOf(readHeard(_post())!), isNull);
      final short = Uint8List.fromList([
        _header(PayloadKind.advert),
        0,
        ...List.filled(31, 1),
      ]);
      expect(advertKeyOf(readHeard(short)!), isNull);
    });
  });

  test('a node ID is the first 8 hex of SHA-256 over the key as hex', () {
    // The server's check value: key bytes 01 to 20 (hex).
    final key = [
      for (var i = 1; i <= 32; i++) i.toRadixString(16).padLeft(2, '0'),
    ].join();
    expect(networkNodeHash(key), 'da755f2f');
    expect(networkNodeHash(key.toUpperCase()), 'da755f2f');
  });

  group('this radio\'s own packets', () {
    final secret = Uint8List.fromList(List.filled(16, 0x11));
    final own = OwnRadio(
      key: _keyOf(0xc4),
      name: 'Placeholder One',
      channelSecrets: [secret],
    );

    bool isOwn(List<int> raw) =>
        isOwnPacket(readHeard(Uint8List.fromList(raw))!, own);

    test('its advert coming back from a repeater', () {
      expect(isOwn(_advert(0xc4, hops: 1)), isTrue);
      expect(isOwn(_advert(0xc5, hops: 1)), isFalse);
    });

    test('a login it sent, by its full key', () {
      List<int> login(int seed) => [
        _header(PayloadKind.anonRequest),
        1,
        0x3d,
        0x77, // destination
        ...List.filled(32, seed),
        1, 2, 3,
      ];
      expect(isOwn(login(0xc4)), isTrue);
      expect(isOwn(login(0xc5)), isFalse);
    });

    test('a direct packet from its one-byte ID', () {
      for (final kind in [
        PayloadKind.text,
        PayloadKind.request,
        PayloadKind.response,
        PayloadKind.path,
      ]) {
        List<int> packet(int from) => [_header(kind), 1, 0x3d, 0x77, from, 9];
        expect(isOwn(packet(0xc4)), isTrue, reason: kind.name);
        expect(isOwn(packet(0xc5)), isFalse, reason: kind.name);
      }
      // An ack names nobody.
      expect(isOwn([_header(PayloadKind.ack), 0, 0xc4, 0xc4]), isFalse);
    });

    test('a channel post under its name, in a channel it has', () {
      // Marked as the channel this radio has, whatever key wrote it.
      List<int> post(String text, {Uint8List? key}) => [
        _header(PayloadKind.groupText),
        1,
        0x3d,
        ..._channelPayload(text, key ?? secret)..[0] = _channelIdOf(secret),
      ];

      expect(isOwn(post('Placeholder One: hello')), isTrue);
      expect(isOwn(post('Placeholder Two: hello')), isFalse);
      expect(isOwn(post('Placeholder One says hi')), isFalse);
      // Another channel that happens to share the one-byte channel ID.
      expect(
        isOwn(
          post(
            'Placeholder One: hello',
            key: Uint8List.fromList(List.filled(16, 0x22)),
          ),
        ),
        isFalse,
      );
    });

    test('nothing is its own before the radio is known', () {
      const nobody = OwnRadio(key: '');
      expect(isOwnPacket(readHeard(_advert(0xc4))!, nobody), isFalse);
    });
  });

  group('summaries', () {
    late List<Map<String, Object?>> sent;
    late bool online;
    late DateTime now;
    late NetworkStatsSharer sharer;

    setUp(() {
      sent = [];
      online = true;
      now = DateTime.utc(2026, 11, 28, 12);
      sharer = NetworkStatsSharer(
        post: (summary) async {
          if (online) sent.add(summary);
          return online;
        },
        clock: () => now,
      );
    });
    tearDown(() => sharer.close());

    test('nothing heard, nothing sent', () async {
      await sharer.send();
      expect(sent, isEmpty);
    });

    test('one summary of what was heard', () async {
      sharer
        ..heard(_advert(1, hops: 2), 4)
        ..heard(_post(hops: 5), 11.5)
        ..heard(_post(), -3);
      await sharer.send();
      expect(sent, [
        {
          'network': 'meshcore',
          'packets': 3,
          'bestSnrDb': 11.5,
          'maxHops': 5,
          'nodes': [_idOf(1)],
        },
      ]);
      // The count starts again.
      await sharer.send();
      expect(sent, hasLength(1));
    });

    test('hops and signal are left out when unknown', () async {
      sharer.heard(
        Uint8List.fromList([_header(PayloadKind.text, route: 2), 0, 7, 8]),
        double.nan,
      );
      await sharer.send();
      expect(sent.single, {'network': 'meshcore', 'packets': 1, 'nodes': []});
    });

    test('numbers stay inside what the server takes', () async {
      for (var i = 0; i < networkStatsMaxPackets + 5; i++) {
        sharer.heard(_post(hops: 63), 99);
      }
      await sharer.send();
      expect(sent.single['packets'], networkStatsMaxPackets);
      expect(sent.single['bestSnrDb'], 60);
      expect(sent.single['maxHops'], 63);
    });

    test('this radio\'s own packets are left out', () async {
      sharer.own = OwnRadio(key: _keyOf(9));
      sharer.heard(_advert(9, hops: 1), 5);
      await sharer.send();
      expect(sent, isEmpty);

      sharer
        ..heard(_advert(9, hops: 1), 5)
        ..heard(_advert(2), 1);
      await sharer.send();
      expect(sent.single['packets'], 1);
      expect(sent.single['nodes'], [_idOf(2)]);
    });

    test('data in a channel of the person is left out, other data counts', () {
      final secret = Uint8List.fromList(List.filled(16, 5));
      Uint8List data(int channel) => Uint8List.fromList([
        _header(PayloadKind.groupData),
        0,
        channel,
        ...List.filled(20, 1),
      ]);
      final mine = sha256.convert(secret).bytes.first;
      sharer
        ..own = OwnRadio(key: _keyOf(9), channelSecrets: [secret])
        ..heard(data(mine), 1);
      return sharer.send().then((_) {
        expect(sent, isEmpty);
        sharer.heard(data(mine ^ 0xFF), 1);
        return sharer.send().then((_) => expect(sent.single['packets'], 1));
      });
    });

    test('never sends a key, only its short ID', () async {
      sharer.heard(_advert(0xee), 1);
      await sharer.send();
      final wire = jsonEncode(sent.single);
      expect(wire, isNot(contains(_keyOf(0xee))));
      expect(wire, isNot(contains('eeee')));
      expect(sent.single.keys, {
        'network',
        'packets',
        'bestSnrDb',
        'maxHops',
        'nodes',
      });
    });

    test('the timer starts at the first packet and sends once', () {
      fakeAsync((async) {
        final posted = <Map<String, Object?>>[];
        final s = NetworkStatsSharer(
          post: (summary) async {
            posted.add(summary);
            return true;
          },
          clock: () => now,
        );
        // Idle: no timer at all.
        async.elapse(const Duration(hours: 1));
        expect(posted, isEmpty);
        expect(async.pendingTimers, isEmpty);

        s.heard(_post(), 1);
        async.elapse(const Duration(minutes: 3));
        s.heard(_post(), 2);
        async.elapse(const Duration(minutes: 1, seconds: 59));
        expect(posted, isEmpty);
        async.elapse(const Duration(seconds: 1));
        expect(posted.single['packets'], 2);

        // Quiet afterwards: nothing more, and no timer left running.
        async.elapse(const Duration(hours: 1));
        expect(posted, hasLength(1));
        expect(async.pendingTimers, isEmpty);

        // The next packet starts the next five minutes.
        s.heard(_post(), 1);
        async.elapse(networkStatsEvery);
        expect(posted, hasLength(2));
        s.close();
      });
    });

    test('a failed send loses its counts but keeps its nodes', () async {
      online = false;
      sharer
        ..heard(_advert(1), 9)
        ..heard(_post(hops: 7), 9);
      await sharer.send();
      expect(sent, isEmpty);

      // Nothing new heard: nothing to send, the node still waits.
      online = true;
      await sharer.send();
      expect(sent, isEmpty);

      sharer.heard(_post(), 2);
      await sharer.send();
      expect(sent.single, {
        'network': 'meshcore',
        'packets': 1,
        'bestSnrDb': 2.0,
        'maxHops': 0,
        'nodes': [_idOf(1)],
      });
    });

    test('a post that throws counts as a failed send', () async {
      var fail = true;
      final posted = <Map<String, Object?>>[];
      final s = NetworkStatsSharer(
        post: (summary) async {
          if (fail) throw const FormatException('no route');
          posted.add(summary);
          return true;
        },
        clock: () => now,
      )..heard(_advert(1), 1);
      await s.send();
      fail = false;
      s.heard(_post(), 1);
      await s.send();
      expect(posted.single['nodes'], [_idOf(1)]);
      s.close();
    });

    test('a node already sent waits six hours before going again', () async {
      sharer.heard(_advert(1), 1);
      await sharer.send();
      expect(sent.last['nodes'], [_idOf(1)]);

      now = now.add(const Duration(hours: 5, minutes: 59));
      sharer.heard(_advert(1), 1);
      await sharer.send();
      expect(sent.last['packets'], 1);
      expect(sent.last['nodes'], isEmpty);

      now = now.add(const Duration(minutes: 1));
      sharer.heard(_advert(1), 1);
      await sharer.send();
      expect(sent.last['nodes'], [_idOf(1)]);
    });

    test('at most 200 nodes a summary, the rest go in the next', () async {
      for (var i = 0; i < 250; i++) {
        sharer.heard(_advertOf(i), 1);
      }
      await sharer.send();
      expect(sent.single['nodes'], hasLength(networkStatsMaxNodes));

      sharer.heard(_post(), 1);
      await sharer.send();
      final second = sent.last['nodes']! as List;
      expect(second, hasLength(50));
      expect({...sent.first['nodes']! as List, ...second}, hasLength(250));
    });

    test('keeps at most 2000 unsent nodes', () async {
      online = false;
      for (var i = 0; i < networkStatsMaxWaiting + 300; i++) {
        sharer.heard(_advertOf(i), 1);
      }
      await sharer.send();
      online = true;
      var total = 0;
      for (var round = 0; round < 20; round++) {
        sharer.heard(_post(), 1);
        await sharer.send();
        final n = (sent.last['nodes']! as List).length;
        if (n == 0) break;
        total += n;
      }
      expect(total, networkStatsMaxWaiting);
    });

    test('closing drops what was waiting and stops the timer', () {
      fakeAsync((async) {
        final posted = <Map<String, Object?>>[];
        final s = NetworkStatsSharer(
          post: (summary) async {
            posted.add(summary);
            return true;
          },
          clock: () => now,
        )..heard(_advert(1), 1);
        s.close();
        expect(async.pendingTimers, isEmpty);
        s.heard(_advert(2), 1);
        async.elapse(const Duration(hours: 1));
        async.flushMicrotasks();
        expect(posted, isEmpty);
        expect(async.pendingTimers, isEmpty);
      });
    });
  });
}

int _channelIdOf(Uint8List secret) => SHA256Digest().process(secret).first;

/// A flooded advert from node number [n], each with its own key.
Uint8List _advertOf(int n) => Uint8List.fromList([
  _header(PayloadKind.advert),
  0,
  n & 0xFF,
  (n >> 8) & 0xFF,
  ...List.filled(30, 0x55),
]);
