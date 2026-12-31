/// The made up nodes of the demo mesh and what they say. None of them
/// exists. What nodes write is in English, like any text from a radio.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:pointycastle/api.dart' show KeyParameter;
import 'package:pointycastle/block/aes.dart';

import '../radio/protocol/bytes.dart';
import '../radio/radio.dart';

/// The key pair of a made up node, always the same for the same [name].
ed.PrivateKey demoKey(String name) => ed.newKeyFromSeed(
  Uint8List.fromList(sha256.convert(utf8.encode('demo mesh: $name')).bytes),
);

/// The public half of [key].
Uint8List demoPublic(ed.PrivateKey key) =>
    Uint8List.fromList(ed.public(key).bytes);

/// One node of the demo mesh.
final class DemoNode {
  DemoNode(
    this.name,
    this.type, {
    required this.latitude,
    required this.longitude,
    this.via = const [],
    this.says = const [],
  });

  final String name;
  final NodeType type;
  final double latitude;
  final double longitude;

  /// The repeaters between the radio and this node, nearest first.
  final List<String> via;

  /// What it posts to the first channel now and then.
  final List<String> says;

  late final privateKey = demoKey(name);
  late final publicKey = demoPublic(privateKey);
}

/// Where the demo radio is. The nodes lie around it.
const demoLatitude = 39.200;
const demoLongitude = -106.350;

/// Everyone on the demo mesh, in the order they turn up.
List<DemoNode> demoNodes() => [
  DemoNode(
    'Ridge Relay',
    NodeType.repeater,
    latitude: 39.228,
    longitude: -106.331,
  ),
  DemoNode(
    'Lake Tower',
    NodeType.repeater,
    latitude: 39.262,
    longitude: -106.382,
    via: ['Ridge Relay'],
  ),
  DemoNode(
    'Mill Creek',
    NodeType.repeater,
    latitude: 39.301,
    longitude: -106.350,
    via: ['Ridge Relay', 'Lake Tower'],
  ),
  DemoNode(
    'Sam (demo)',
    NodeType.chat,
    latitude: 39.236,
    longitude: -106.302,
    via: ['Ridge Relay'],
    says: [
      'Morning all. Clear skies on the ridge.',
      'Anyone near the lake today?',
      'Heading back down, home in an hour.',
    ],
  ),
  DemoNode(
    'Robin (demo)',
    NodeType.chat,
    latitude: 39.191,
    longitude: -106.341,
    says: [
      'Hearing Ridge Relay very well from here.',
      'New antenna is up. Much better.',
    ],
  ),
  DemoNode(
    'Alex (demo)',
    NodeType.chat,
    latitude: 39.274,
    longitude: -106.371,
    via: ['Ridge Relay', 'Lake Tower'],
    says: ['At the lake now. Two hops to you.', 'Path by the creek is dry.'],
  ),
  DemoNode(
    'Hilltop Room',
    NodeType.room,
    latitude: 39.219,
    longitude: -106.322,
    via: ['Ridge Relay'],
  ),
  DemoNode(
    'Orchard Sensor',
    NodeType.sensor,
    latitude: 39.196,
    longitude: -106.358,
  ),
];

/// The secret of the demo's own first channel. Not a real channel's.
final demoChannelSecret = Uint8List.fromList(
  sha256.convert(utf8.encode('demo mesh channel')).bytes.sublist(0, 16),
);

/// The packet [name] would put on the air about itself, signed with [key],
/// after the repeaters with the one byte IDs in [path].
Uint8List demoAdvert({
  required ed.PrivateKey key,
  required String name,
  required NodeType type,
  required int at,
  double? latitude,
  double? longitude,
  List<int> path = const [],
}) {
  final placed = latitude != null && longitude != null;
  final about = FrameWriter()..u8(0x80 | (placed ? 0x10 : 0) | type.value);
  if (placed) {
    about
      ..i32((latitude * 1e6).round())
      ..i32((longitude * 1e6).round());
  }
  about.string(name);
  final data = about.toBytes();
  final public = demoPublic(key);
  final time = (FrameWriter()..u32(at)).toBytes();
  final signature = ed.sign(
    key,
    Uint8List.fromList([...public, ...time, ...data]),
  );
  return Uint8List.fromList([
    PayloadKind.advert.value << 2 | RouteKind.flood.index,
    path.length,
    ...path,
    ...public,
    ...time,
    ...signature,
    ...data,
  ]);
}

/// The packet a channel post travels in, after the repeaters in [path].
/// [text] has the sender's name in front.
Uint8List demoPost({
  required String text,
  required List<int> secret,
  required int at,
  List<int> path = const [],
}) {
  final plain = BytesBuilder()
    ..add(
      (FrameWriter()
            ..u32(at)
            ..u8(0)
            ..string(text))
          .toBytes(),
    );
  if (plain.length % 16 != 0) plain.add(Uint8List(16 - plain.length % 16));
  final input = plain.toBytes();
  final cipher = Uint8List(input.length);
  final aes = AESEngine()..init(true, KeyParameter(Uint8List.fromList(secret)));
  for (var i = 0; i < input.length; i += 16) {
    aes.processBlock(input, i, cipher, i);
  }
  return Uint8List.fromList([
    PayloadKind.groupText.value << 2 | RouteKind.flood.index,
    path.length,
    ...path,
    sha256.convert(secret).bytes.first,
    ...Hmac(sha256, secret).convert(cipher).bytes.take(2),
    ...cipher,
  ]);
}
