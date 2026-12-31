/// Region scoping: repeaters that allow a region pass on floods marked with
/// that region's code. The code is keyed by the region name, so a code can
/// only be recognised by trying names the app already knows.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import 'packet_header.dart';

/// [name] without a leading # or spaces, lower case. Null when empty.
String? cleanRegionName(String? name) {
  var n = name?.trim().toLowerCase() ?? '';
  while (n.startsWith('#')) {
    n = n.substring(1).trim();
  }
  return n.isEmpty ? null : n;
}

/// The names in a comma or space separated [list], without repeats.
List<String> regionNames(String? list) => {
  for (final part in (list ?? '').split(RegExp(r'[,\s]+')))
    ?cleanRegionName(part),
}.toList();

/// The 16-byte key of public region [name].
Uint8List regionKey(String name) => Uint8List.fromList(
  sha256
      .convert('#${cleanRegionName(name) ?? ''}'.codeUnits)
      .bytes
      .sublist(0, 16),
);

/// The code a packet of [payloadType] carrying [payload] has under [key].
int regionCode(Uint8List key, int payloadType, List<int> payload) {
  final mac = Hmac(sha256, key).convert([payloadType, ...payload]).bytes;
  final code = mac[0] | (mac[1] << 8);
  // The firmware reserves 0000 and FFFF.
  if (code == 0) return 1;
  if (code == 0xFFFF) return 0xFFFE;
  return code;
}

/// A region-scoped channel post heard on air.
typedef ScopedPost = ({int channelHash, String region, Uint8List payload});

/// [raw] as a scoped channel post in one of [regions]. Null for anything
/// else, including a region not in the list.
ScopedPost? scopedPost(Uint8List raw, List<String> regions) {
  final header = PacketHeader.parse(raw);
  final channelHash = header?.channelHash;
  if (header == null ||
      channelHash == null ||
      header.route != RouteKind.transportFlood) {
    return null;
  }
  final payload = Uint8List.sublistView(raw, raw.length - header.payloadLength);
  final code = raw[1] | (raw[2] << 8);
  for (final region in regions) {
    if (regionCode(regionKey(region), header.payload.value, payload) == code) {
      return (channelHash: channelHash, region: region, payload: payload);
    }
  }
  return null;
}

/// [raw] as a channel post sent in some region, whichever it is. Null for
/// anything else. Use [scopedPost] first to put a name to the region.
({int channelHash, Uint8List payload})? regionalPost(Uint8List raw) {
  final header = PacketHeader.parse(raw);
  final channelHash = header?.channelHash;
  if (header == null ||
      channelHash == null ||
      header.route != RouteKind.transportFlood) {
    return null;
  }
  return (
    channelHash: channelHash,
    payload: Uint8List.sublistView(raw, raw.length - header.payloadLength),
  );
}

/// The sender's timestamp inside channel post [payload] (key hash, 2-byte
/// MAC, then AES blocks), or null if it holds no whole block.
int? channelPostTime(Uint8List payload, Uint8List secret) {
  if (payload.length < 3 + 16 || secret.length < 16) return null;
  final aes = AESEngine()
    ..init(false, KeyParameter(Uint8List.sublistView(secret, 0, 16)));
  final block = Uint8List(16);
  aes.processBlock(payload, 3, block, 0);
  return ByteData.sublistView(block).getUint32(0, Endian.little);
}

/// Who sent channel post [payload] and when, by the sender's clock, and all
/// of its text, name included. Null when its 2 byte check doesn't fit
/// [secret], or the text doesn't start with a name, a colon and a space, as
/// the firmware writes it.
({int sentAt, String sender, String text})? openChannelPost(
  Uint8List payload,
  Uint8List secret,
) {
  final size = payload.length - 3;
  if (size < 16 || size % 16 != 0 || secret.length < 16) return null;
  final check = Hmac(
    sha256,
    secret,
  ).convert(Uint8List.sublistView(payload, 3)).bytes;
  if (check[0] != payload[1] || check[1] != payload[2]) return null;
  final aes = AESEngine()
    ..init(false, KeyParameter(Uint8List.sublistView(secret, 0, 16)));
  final plain = Uint8List(size);
  for (var i = 0; i < size; i += 16) {
    aes.processBlock(payload, 3 + i, plain, i);
  }
  // Time (4 bytes), the text's type (plain is 0), then the text.
  if (plain[4] >> 2 != 0) return null;
  final colon = _indexOfPair(plain, 0x3A, 0x20, from: 5);
  if (colon < 0) return null;
  var end = plain.length;
  while (end > colon + 2 && plain[end - 1] == 0) {
    end--;
  }
  try {
    return (
      sentAt: ByteData.sublistView(plain).getUint32(0, Endian.little),
      sender: utf8.decode(plain.sublist(5, colon)),
      text: utf8.decode(plain.sublist(5, end), allowMalformed: true),
    );
  } on FormatException {
    return null; // opened with the wrong key
  }
}

int _indexOfPair(Uint8List bytes, int a, int b, {required int from}) {
  for (var i = from; i + 1 < bytes.length; i++) {
    if (bytes[i] == 0) return -1;
    if (bytes[i] == a && bytes[i + 1] == b) return i;
  }
  return -1;
}
