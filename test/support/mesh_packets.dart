import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:notoryx_core/radio/radio.dart';
import 'package:pointycastle/api.dart' show KeyParameter;
import 'package:pointycastle/block/aes.dart';

import 'radio_frames.dart' show i32, u32;

/// A channel post as a radio hears it on the air, after the one byte IDs in
/// [path].
Uint8List postPacket(
  String text, {
  required List<int> secret,
  required int at,
  List<int> path = const [],
}) {
  final plain = [...u32(at), 0, ...utf8.encode(text)];
  while (plain.length % 16 != 0) {
    plain.add(0);
  }
  final key = Uint8List.fromList(secret.sublist(0, 16));
  final aes = AESEngine()..init(true, KeyParameter(key));
  final input = Uint8List.fromList(plain);
  final cipher = Uint8List(plain.length);
  for (var i = 0; i < plain.length; i += 16) {
    aes.processBlock(input, i, cipher, i);
  }
  return Uint8List.fromList([
    (5 << 2) | 1, // a channel post, flooded
    path.length,
    ...path,
    sha256.convert(secret).bytes.first,
    ...Hmac(sha256, secret).convert(cipher).bytes.take(2),
    ...cipher,
  ]);
}

/// A packet of [kind] with [payload], after the one byte IDs in [path].
Uint8List rawPacket(
  PayloadKind kind,
  List<int> payload, {
  List<int> path = const [],
}) => Uint8List.fromList([
  (kind.value << 2) | 1, // flooded
  path.length,
  ...path,
  ...payload,
]);

/// The packet a node puts on the air about itself, signed with its own key
/// unless [forged]. [seed] stands for the node.
({Uint8List packet, String publicKey}) signedAdvert(
  String name, {
  int seed = 1,
  int at = 1700000000,
  NodeType type = NodeType.repeater,
  double? latitude,
  double? longitude,
  bool forged = false,
}) {
  final private = ed.newKeyFromSeed(Uint8List.fromList(List.filled(32, seed)));
  final public = ed.public(private).bytes;
  final data = [
    0x80 | (latitude == null ? 0 : 0x10) | type.value,
    if (latitude != null) ...i32((latitude * 1e6).round()),
    if (longitude != null) ...i32((longitude * 1e6).round()),
    ...utf8.encode(name),
  ];
  final signature = ed.sign(
    private,
    Uint8List.fromList([...public, ...u32(at), ...data]),
  );
  if (forged) signature[5] ^= 1;
  return (
    packet: Uint8List.fromList([
      0x11, // an advert, flooded
      0,
      ...public,
      ...u32(at),
      ...signature,
      ...data,
    ]),
    publicKey: toHex(Uint8List.fromList(public)),
  );
}
