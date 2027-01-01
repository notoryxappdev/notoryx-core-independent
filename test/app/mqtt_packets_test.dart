// The messages to and from an MQTT server, the packets waiting for one, and
// the posts taken in.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/channel_cleanup.dart'
    show channelKeepDaysSetting;
import 'package:notoryx_core/app/internet_posts.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/mqtt_backlog.dart';
import 'package:notoryx_core/app/mqtt_packets.dart';
import 'package:notoryx_core/app/mqtt_servers.dart';
import 'package:notoryx_core/app/network_stats_share.dart'
    show OwnRadio, readHeard;
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/mesh_packets.dart';

const _server = MqttServer(id: 'main', region: 'XYZ', share: true);
final _secret = Uint8List.fromList(List.filled(16, 0x11));
final _packet = postPacket(
  'Sam: hello',
  secret: _secret,
  at: 1000,
  path: [0xAA],
);
final _at = DateTime.utc(2026, 1, 2, 3, 4, 5);

String _message([Map<String, Object?> change = const {}]) => jsonEncode({
  'origin': 'Ridge Relay',
  'origin_id': 'CD' * 32,
  'type': 'PACKET',
  'direction': 'rx',
  'raw': toHex(_packet),
  'SNR': '-3.5',
  'RSSI': -101,
  ...change,
});

MqttHeard? _read(String message, {String topic = 'meshcore/XYZ/CD/packets'}) =>
    readMqttMessage(topic, Uint8List.fromList(utf8.encode(message)), _at);

Message _heard(String body) => Message(
  id: 1,
  radioKey: 'k',
  kind: MessageKind.channel,
  thread: Threads.channel(1),
  outgoing: false,
  body: body,
  senderName: 'Sam',
  sentAt: 1000,
  storedAt: 1000000,
  status: MessageStatus.received,
  attempts: 0,
  textType: 0,
);

void main() {
  test('topics', () {
    expect(mqttPacketTopic(_server, 'ab'), 'meshcore/XYZ/AB/packets');
    expect(mqttStatusTopic(_server, 'ab'), 'meshcore/XYZ/AB/status');
    expect(mqttListenTopic(_server), 'meshcore/XYZ/+/packets');
    expect(
      mqttListenTopic(const MqttServer(id: 'main')),
      'meshcore/+/+/packets',
    );
    expect(
      mqttPacketTopic(
        const MqttServer(id: 'main', ownTopic: 'a/{radio}/b'),
        'ab',
      ),
      'a/ab/b',
    );
  });

  test('a packet as others expect it', () {
    final j = jsonDecode(
      mqttPacketMessage(
        raw: _packet,
        snr: -3.5,
        rssi: -101,
        at: _at,
        observer: 'ab' * 32,
        name: 'Ridge Relay',
      )!,
    ) as Map<String, Object?>;
    final payload = _packet.sublist(3);
    expect(j, {
      'origin': 'Ridge Relay',
      'origin_id': 'AB' * 32,
      'timestamp': '2026-01-02T03:04:05.000Z',
      'type': 'PACKET',
      'direction': 'rx',
      'time': '03:04:05',
      'date': '2/1/2026',
      'len': '${_packet.length}',
      'packet_type': '5',
      'route': 'F',
      'payload_len': '${payload.length}',
      'raw': toHex(_packet).toUpperCase(),
      'SNR': '${(-3.5).round()}',
      'RSSI': '-101',
      'hash': toHex(sha256.convert([5, ...payload]).bytes.sublist(0, 8))
          .toUpperCase(),
    });
  });

  test('a pass is signed by the key it names', () async {
    final key = ed.newKeyFromSeed(Uint8List.fromList(List.filled(32, 3)));
    final public = Uint8List.fromList(ed.public(key).bytes);
    final token = await mqttToken(
      observer: toHex(public),
      host: 'mqtt.example.org',
      now: _at,
      app: 'app',
      version: '1',
      sign: (data) async => ed.sign(key, Uint8List.fromList(data)),
    );
    final [head, claims, signature] = token.split('.');
    Object? open(String part) =>
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(part))));
    expect(open(head), {'alg': 'Ed25519', 'typ': 'JWT'});
    final c = open(claims)! as Map<String, Object?>;
    expect(c['publicKey'], toHex(public).toUpperCase());
    expect(c['aud'], 'mqtt.example.org');
    expect((c['exp']! as int) - (c['iat']! as int), 3600);
    expect(
      ed.verify(
        ed.PublicKey(public),
        ascii.encode('$head.$claims'),
        fromHex(signature.toLowerCase()),
      ),
      isTrue,
    );
  });

  test('what was, or could have been, sent from here', () {
    final own = [
      OwnRadio(key: 'ab' * 32, name: 'Base', channelSecrets: [_secret]),
      OwnRadio(key: 'ab' * 32, name: 'Old name', channelSecrets: [_secret]),
    ];
    Uint8List post(String text, {List<int> path = const []}) =>
        postPacket(text, secret: _secret, at: 7, path: path);
    final hash = sha256.convert(_secret).bytes.first;
    for (final (packet, may) in [
      (post('Sam: hi'), false),
      (post('Base: hi'), true),
      (post('Old name: hi'), true),
      (post('Sam: hi', path: [0x10, 0xAB]), true), // passed on by this radio
      (post('Sam: hi', path: [0x10, 0x11]), false),
      (postPacket('Base: hi', secret: List.filled(16, 9), at: 7), false),
      (rawPacket(PayloadKind.groupData, [hash, ...List.filled(18, 1)]), true),
      (
        rawPacket(PayloadKind.groupData, [hash ^ 1, ...List.filled(18, 1)]),
        false,
      ),
      (rawPacket(PayloadKind.advert, List.filled(110, 0xAB)), true),
      (rawPacket(PayloadKind.advert, List.filled(110, 0xCD)), false),
      (rawPacket(PayloadKind.text, [0x01, 0x02, 3, 4]), false),
      (rawPacket(PayloadKind.text, [0x01, 0xAB, 3, 4]), true),
      for (final kind in [
        PayloadKind.trace,
        PayloadKind.control,
        PayloadKind.ack,
        PayloadKind.multipart,
        PayloadKind.rawCustom,
      ])
        (rawPacket(kind, List.filled(20, 1)), true),
      (Uint8List.fromList([1]), true),
    ]) {
      expect(mqttMayBeOwn(packet, own), may, reason: toHex(packet));
    }
    expect(mqttMayBeOwn(post('Sam: hi'), const []), isTrue);
  });

  test('confirmations, traces and parts are direct traffic', () {
    final direct = MqttServer.fromJson({
      ..._server.toJson(),
      'shareDirect': true,
    })!;
    for (final kind in [
      PayloadKind.ack,
      PayloadKind.trace,
      PayloadKind.multipart,
    ]) {
      expect(mqttMayShare(_server, kind, own: false), isFalse);
      expect(mqttMayShare(direct, kind, own: false), isTrue);
    }
    expect(mqttMayShare(_server, PayloadKind.groupData, own: false), isTrue);
  });

  test('only a server that was never saved again gets really everything', () {
    final earlier = MqttServer.fromEarlier(
      '{"enabled":true,"host":"mqtt.example.org","topic":"a/{radio}"}',
    )!;
    final saved = MqttServer.fromJson({
      ...earlier.toJson(),
      'carriedOver': false,
    })!;
    expect((saved.shareDirect, saved.shareOwn), (true, true));
    expect(saved.ownTopic, 'a/{radio}');
    for (final kind in [null, PayloadKind.rawCustom, PayloadKind.unknown]) {
      expect(mqttMayShare(earlier, kind, own: true), isTrue);
      expect(mqttMayShare(saved, kind, own: true), isFalse);
    }
  });

  group('from strangers', () {
    test('a proper message is read', () {
      final h = _read(_message())!;
      expect(h.packet.kind, PayloadKind.groupText);
      expect(h.observerName, 'Ridge Relay');
      expect((h.snr, h.rssi, h.region), (-3.5, -101, 'XYZ'));
      expect(h.hash, mqttPacketHash(_packet, readHeard(_packet)!));
    });

    test('anything else isn’t', () {
      for (final bad in [
        '',
        'null',
        '[]',
        '{',
        _message({'type': 'STATUS'}),
        _message({'direction': 'tx'}),
        _message({'raw': null}),
        _message({'raw': 'xyz1'}),
        _message({'raw': 'abc'}),
        _message({'raw': '15'}),
        _message({'raw': '15${'00' * 300}'}),
        _message({'origin': 'x' * 5000}),
        '[' * 4000,
      ]) {
        expect(
          _read(bad),
          isNull,
          reason: bad.substring(0, bad.length.clamp(0, 60)),
        );
      }
      expect(
        readMqttMessage('t', Uint8List.fromList([0xFF, 0xFE]), _at),
        isNull,
      );
    });

    test('names can’t hide or turn anything, and numbers stay sane', () {
      final h = _read(
        _message({
          'origin': 'Ri\u202Edge\n\u200BRelay ${'x' * 60}',
          'SNR': '1e9',
          'RSSI': 'NaN',
        }),
        topic: 'a/<b>/c/packets',
      )!;
      expect(h.observerName, startsWith('Ri dge  Relay'));
      expect(h.observerName.length, 32);
      expect((h.snr, h.rssi, h.region), (null, null, ''));
    });
  });

  group('waiting', () {
    WaitingPacket packet(int n, DateTime at) => WaitingPacket(
      raw: Uint8List.fromList([n]),
      snr: 1.5,
      rssi: -80,
      at: at,
      own: n.isEven,
    );

    test('the oldest go when there are too many or they are too old', () {
      final b = MqttBacklog(most: 3, keep: const Duration(hours: 1));
      for (var i = 0; i < 5; i++) {
        b.add(packet(i, _at.add(Duration(minutes: i))), _at);
      }
      expect(b.length, 3);
      expect(b.first!.raw, [2]);
      b.trim(_at.add(const Duration(minutes: 63, seconds: 30)));
      expect(b.length, 1);
    });

    test('survives a restart, in order and with its marks', () {
      final a = MqttBacklog()
        ..add(packet(1, _at), _at)
        ..add(packet(2, _at), _at);
      final b = MqttBacklog()
        ..add(packet(3, _at), _at)
        ..restore(a.toJson(), _at);
      expect(b.length, 3);
      expect(b.first!.raw, [1]);
      expect(b.first!.own, isFalse);
      b.removeFirst();
      expect(b.first!.own, isTrue);
      expect(b.first!.snr, 1.5);
      expect((MqttBacklog()..restore('junk', _at)).isEmpty, isTrue);
      expect((MqttBacklog()..restore('[1,["%",1,1,1]]', _at)).isEmpty, isTrue);
    });

    test('the limit counts what went out in the last minute', () {
      final limit = MinuteLimit(2)..sent(_at);
      final later = _at.add(const Duration(seconds: 20));
      expect(limit.wait(later), Duration.zero);
      limit.sent(later);
      expect(limit.wait(later), const Duration(seconds: 40));
      expect(limit.wait(_at.add(const Duration(minutes: 1))), Duration.zero);
      // The clock was set back.
      expect(limit.wait(DateTime.utc(2020)), Duration.zero);
    });
  });

  group('posts from the internet', () {
    test('only open with the channel’s own key, unchanged', () {
      final payload = readHeard(_packet)!.payload;
      final post = openInternetPost(payload, _secret)!;
      expect((post.sender, post.body, post.sentAt), ('Sam', 'hello', 1000));
      expect(
        openInternetPost(payload, Uint8List.fromList(List.filled(16, 2))),
        isNull,
      );
      for (var i = 0; i < payload.length; i++) {
        final changed = Uint8List.fromList(payload)..[i] ^= 1;
        expect(openInternetPost(changed, _secret), isNull, reason: '$i');
      }
      expect(openInternetPost(Uint8List(2), _secret), isNull);
      final nameless = postPacket('no name', secret: _secret, at: 1);
      expect(openInternetPost(readHeard(nameless)!.payload, _secret), isNull);
    });

    test('are expanded before anything looks at them', () {
      final long = 'the weather at the hut is good and ' * 7;
      for (final text in ['the weather at the hut is good', long.trim()]) {
        final wire = smazWrap(text);
        expect(wire, startsWith('s:'));
        final packet = postPacket('Sam: $wire', secret: _secret, at: 1000);
        final post = openInternetPost(readHeard(packet)!.payload, _secret)!;
        expect(post.body, tidyStranger(text, 200));
        // The copy the radio heard, stored in full, is the same post.
        final kept = InternetPost(
          channel: 'a',
          sender: post.sender,
          body: post.body,
          sentAt: post.sentAt,
          gotAt: 9,
        );
        expect(
          internetPostsToShow([kept], [_heard(text)], channel: 'a'),
          isEmpty,
        );
        expect(kept.isCopyOf(_heard(text)), isTrue);
        // One an earlier version kept as it came is read right too.
        expect(
          InternetPost.fromJson({...kept.toJson(), 'b': wire})!.body,
          post.body,
        );
      }
      // Filters see the words.
      final wire = smazWrap('the cheap offer of the day');
      final packet = postPacket('Sam: $wire', secret: _secret, at: 1000);
      final post = openInternetPost(readHeard(packet)!.payload, _secret)!;
      expect(
        FilterSetup(rules: [FilterRule(id: 1, words: 'cheap')])
            .verdictOn(post.body),
        isNotNull,
      );
      // More than any packet can hold is refused.
      final huge = postPacket('Sam: ${'x' * 400}', secret: _secret, at: 1);
      expect(openInternetPost(readHeard(huge)!.payload, _secret), isNull);
    });

    late MeshDatabase db;
    late MeshStore store;
    late DateTime now;
    setUp(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      now = _at;
      addTearDown(db.close);
    });

    InternetPostKeeper keeper() =>
        InternetPostKeeper(store: store, radioKey: 'k', clock: () => now)
          ..channels = [
            Channel(radioKey: 'k', slot: 1, name: '#trail', secret: _secret),
          ];

    Future<List<InternetPost>> kept() async => [
      for (final j
          in jsonDecode(await store.setting('inetposts:k') ?? '[]') as List)
        InternetPost.fromJson(j)!,
    ];

    test('are kept once, for as long as channel messages are', () async {
      final k = keeper();
      expect(k.heard(readHeard(_packet)!), isTrue);
      expect(k.heard(readHeard(_packet)!), isTrue);
      expect(
        k.heard(
          readHeard(postPacket('A: b', secret: List.filled(16, 9), at: 1))!,
        ),
        isFalse,
      );
      await k.close();
      expect((await kept()).single.body, 'hello');
      expect(await store.setting('inetposts:k'), isNot(contains('1111')));

      await store.saveSetting(channelKeepDaysSetting, '3');
      await forgetOldInternetPosts(store, _at.add(const Duration(days: 2)));
      expect(await kept(), hasLength(1));
      await forgetOldInternetPosts(store, _at.add(const Duration(days: 4)));
      expect(await store.setting('inetposts:k'), isNull);
    });

    test('at most three hundred', () async {
      final k = keeper();
      for (var i = 0; i < 310; i++) {
        k.heard(readHeard(postPacket('A: $i', secret: _secret, at: i))!);
      }
      await k.close();
      final all = await kept();
      expect(all, hasLength(internetPostsMax));
      expect(all.last.body, '309');
    });

    test('step aside for the real message and for blocked names', () {
      InternetPost post(String body, {String by = 'Sam', String c = 'a'}) =>
          InternetPost(channel: c, sender: by, body: body, sentAt: 5, gotAt: 9);
      final shown = internetPostsToShow(
        [post('one'), post('two', by: 'Rude'), post('three', c: 'b')],
        const [],
        channel: 'a',
        blocked: {'Rude'},
      );
      expect([for (final p in shown) p.body], ['one']);
      expect(
        internetPostsToShow(
          [post('one'), post('two', by: 'Flagged')],
          const [],
          channel: 'a',
          hidesName: (name) => name == 'Flagged',
        ).single.body,
        'one',
      );
    });
  });
}
