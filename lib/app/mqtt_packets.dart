/// What goes to and comes from an MQTT server: the topics, the messages, the
/// choice of which packets may leave the phone, and the signed sign-in.
///
/// Nothing here connects to anything; mqtt_bridge.dart does.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../radio/radio.dart';
import 'mqtt_servers.dart';
import 'network_stats_share.dart'
    show HeardPacket, OwnRadio, isOwnPacket, readHeard;

/// The largest message taken in from a server, in bytes.
const mqttMaxIncoming = 4096;

/// The longest packet a radio sends, in bytes.
const _maxPacket = 255;

String _place(MqttServer s) => '${s.prefix}/${s.region}';

/// Where packets go when sent under [observer], a public key in hex.
String mqttPacketTopic(MqttServer s, String observer) => switch (s.ownTopic) {
  final topic? => topic.replaceAll('{radio}', observer),
  null => '${_place(s)}/${observer.toUpperCase()}/packets',
};

/// Where it says whether this observer is there.
String mqttStatusTopic(MqttServer s, String observer) =>
    '${_place(s)}/${observer.toUpperCase()}/status';

/// What to listen to: everyone's packets in the region, or in all of them.
String mqttListenTopic(MqttServer s) =>
    '${s.prefix}/${s.region.isEmpty ? '+' : s.region}/+/packets';

const _shared = {
  PayloadKind.advert,
  PayloadKind.groupText,
  PayloadKind.groupData,
  PayloadKind.control,
};

/// What passes between two nodes, or tells who is in touch with whom.
const _direct = {
  PayloadKind.ack,
  PayloadKind.multipart,
  PayloadKind.trace,
  PayloadKind.request,
  PayloadKind.response,
  PayloadKind.text,
  PayloadKind.anonRequest,
  PayloadKind.path,
};

/// Whether the choices made for [s] let a packet out. [kind] is null for
/// something that can't be read as a packet, and [own] is what
/// [mqttMayBeOwn] says about it.
bool mqttMayShare(MqttServer s, PayloadKind? kind, {required bool own}) {
  if (!s.share || (own && !s.shareOwn)) return false;
  // Until its settings are saved again, a server from an earlier version gets
  // everything the radio heard, as it always did.
  if (s.carriedOver) return true;
  return _shared.contains(kind) || (s.shareDirect && _direct.contains(kind));
}

/// Whether the packet [raw] was, or could have been, sent by this app or its
/// radio. [own] is the radio with its channels, once for each name it had;
/// empty while that isn't known yet.
///
/// Only what is surely someone else's gets a no. Confirmations, traces and
/// control packets don't say who sent them, and data in one of the person's
/// channels may be a photo or a signature of theirs.
bool mqttMayBeOwn(Uint8List raw, List<OwnRadio> own) {
  final packet = readHeard(raw);
  if (packet == null || packet.payload.isEmpty || own.isEmpty) return true;
  if (own.any((o) => isOwnPacket(packet, o))) return true;
  // Passed on by this radio.
  if (packet.hops != null) {
    final hops = PacketHeader.parse(raw)?.hops ?? const <String>[];
    if (own.any((o) => hops.any(o.key.toLowerCase().startsWith))) return true;
  }
  final payload = packet.payload;
  bool inOwnChannel(OwnRadio o) => o.channelSecrets.any(
    (secret) => sha256.convert(secret).bytes.first == payload[0],
  );
  return switch (packet.kind) {
    PayloadKind.advert => payload.length < 32,
    // Which name it was posted under tells, so there has to be one.
    PayloadKind.groupText => own.any(
      (o) => o.name.trim().isEmpty && inOwnChannel(o),
    ),
    PayloadKind.groupData => own.any(inOwnChannel),
    PayloadKind.text ||
    PayloadKind.request ||
    PayloadKind.response ||
    PayloadKind.path => payload.length < 2,
    PayloadKind.anonRequest => payload.length < 33,
    _ => true,
  };
}

/// A packet's own mark: the same for every copy of it, however it came.
String mqttPacketHash(Uint8List raw, HeardPacket packet) => toHex(
  sha256.convert([(raw[0] >> 2) & 0x0F, ...packet.payload]).bytes.sublist(0, 8),
).toUpperCase();

String _two(int n) => n.toString().padLeft(2, '0');

/// One heard packet as the message for [mqttPacketTopic]. Null when [raw]
/// can't be read as a packet.
String? mqttPacketMessage({
  required Uint8List raw,
  required double snr,
  required int rssi,
  required DateTime at,
  required String observer,
  required String name,
}) {
  final packet = readHeard(raw);
  if (packet == null) return null;
  final key = observer.toUpperCase();
  final t = at.toUtc();
  final direct = switch (RouteKind.values[raw[0] & 0x03]) {
    RouteKind.direct || RouteKind.transportDirect => true,
    _ => false,
  };
  return jsonEncode({
    'origin': _originName(name, key),
    'origin_id': key,
    'timestamp': t.toIso8601String(),
    'type': 'PACKET',
    'direction': 'rx',
    'time': '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}',
    'date': '${t.day}/${t.month}/${t.year}',
    'len': '${raw.length}',
    'packet_type': '${(raw[0] >> 2) & 0x0F}',
    'route': direct ? 'D' : 'F',
    'payload_len': '${packet.payload.length}',
    'raw': toHex(raw).toUpperCase(),
    'SNR': '${snr.isFinite ? snr.round() : 0}',
    'RSSI': '$rssi',
    'hash': mqttPacketHash(raw, packet),
  });
}

String _originName(String name, String key) => name.trim().isNotEmpty
    ? name.trim()
    : key.substring(0, key.length < 8 ? key.length : 8);

/// One heard packet in the earlier message format.
String packetJson(RxLog rx, {required String radioKey, required DateTime at}) {
  final header = PacketHeader.parse(rx.packet);
  return jsonEncode({
    'time': at.toUtc().toIso8601String(),
    'observer': radioKey,
    'snr': rx.snr,
    'rssi': rx.rssi,
    'raw': toHex(rx.packet),
    if (header != null) ...{
      'route': header.route.name,
      'type': header.payload.name,
      'hops': header.hops,
    },
  });
}

/// A number without needless zeros at the end: 910.525, 62.5, 250.
String _plain(double v) {
  final text = v.toStringAsFixed(6);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// The message saying that this observer is there, or that it left.
String mqttStatusMessage({
  required bool online,
  required DateTime at,
  required String observer,
  required SelfInfo? self,
  required DeviceInfo? device,
  required String client,
}) {
  final key = observer.toUpperCase();
  String known(String? s) => s == null || s.trim().isEmpty ? 'unknown' : s;
  return jsonEncode({
    'status': online ? 'online' : 'offline',
    'timestamp': at.toUtc().toIso8601String(),
    'origin': _originName(self?.name ?? '', key),
    'origin_id': key,
    'radio': self == null
        ? 'unknown'
        : [
            _plain(self.frequencyMhz),
            _plain(self.bandwidthKhz),
            '${self.spreadingFactor}',
            '${self.codingRate}',
          ].join(','),
    'model': known(device?.manufacturer),
    'firmware_version': known(device?.firmwareVersion),
    'client_version': client,
  });
}

// Signing in with a signed token

/// How long a token lasts, and how long before its end a new one is made.
const mqttTokenLife = Duration(hours: 1);
const mqttTokenEarly = Duration(minutes: 5);

/// The user name that goes with a token for [observer].
String mqttTokenUser(String observer) => 'v1_${observer.toUpperCase()}';

String _base64(Object json) =>
    base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

/// A token for the server at [host], good for [mqttTokenLife] from [now],
/// signed through [sign].
Future<String> mqttToken({
  required String observer,
  required String host,
  required DateTime now,
  required String app,
  required String version,
  required Future<List<int>> Function(List<int> data) sign,
}) async {
  final from = now.millisecondsSinceEpoch ~/ 1000;
  final head = _base64({'alg': 'Ed25519', 'typ': 'JWT'});
  final claims = _base64({
    'publicKey': observer.toUpperCase(),
    'iat': from,
    'exp': from + mqttTokenLife.inSeconds,
    'aud': host,
    'client': '$app/$version',
    'app': app,
    'version': version,
  });
  final signature = await sign(ascii.encode('$head.$claims'));
  if (signature.length != 64) {
    throw const FormatException('not an Ed25519 signature');
  }
  return '$head.$claims.${toHex(signature).toUpperCase()}';
}

// Packets from others

/// A packet someone shared through a server. Nothing proves who did, or
/// that a radio ever heard it.
final class MqttHeard {
  const MqttHeard({
    required this.raw,
    required this.packet,
    required this.hash,
    required this.observer,
    required this.observerName,
    required this.region,
    required this.snr,
    required this.rssi,
    required this.at,
  });

  final Uint8List raw;
  final HeardPacket packet;
  final String hash;

  /// The key it says it was heard by, in capitals, at most 64 characters.
  final String observer;

  /// The name it gives, at most 32 characters, with nothing invisible in it.
  final String observerName;
  final String region;
  final double? snr;
  final int? rssi;

  /// When this phone got it.
  final DateTime at;

  RouteKind get route => RouteKind.values[raw[0] & 0x03];
}

/// Reads a message from a server. Null for anything that isn't exactly what
/// it should be: these come from strangers.
MqttHeard? readMqttMessage(String topic, Uint8List payload, DateTime at) {
  if (payload.length > mqttMaxIncoming || topic.length > 512) return null;
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(payload));
  } on FormatException {
    return null;
  }
  if (json is! Map<String, Object?> || json['type'] != 'PACKET') return null;
  if (json.containsKey('direction') && json['direction'] != 'rx') return null;
  final hex = json['raw'];
  if (hex is! String ||
      hex.length < 4 ||
      hex.length > _maxPacket * 2 ||
      hex.length.isOdd ||
      !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
    return null;
  }
  final raw = fromHex(hex);
  final packet = readHeard(raw);
  if (packet == null) return null;
  final parts = topic.split('/');
  final region = parts.length < 3 ? '' : parts[parts.length - 3];
  return MqttHeard(
    raw: raw,
    packet: packet,
    hash: mqttPacketHash(raw, packet),
    observer: tidyStranger(json['origin_id'], 64).toUpperCase(),
    observerName: tidyStranger(json['origin'], 32),
    region: RegExp(r'^[A-Z0-9]{2,8}$').hasMatch(region) ? region : '',
    snr: _within(json['SNR'], 100),
    rssi: _within(json['RSSI'], 300)?.round(),
    at: at,
  );
}

double? _within(Object? v, double most) {
  final n = switch (v) {
    final num n => n.toDouble(),
    final String s when s.length <= 12 => double.tryParse(s),
    _ => null,
  };
  return n == null || !n.isFinite || n.abs() > most ? null : n;
}

/// Text from a stranger, at most [most] characters, without line breaks or
/// marks that can't be seen or turn the text around them the other way. The
/// one that joins emoji stays.
String tidyStranger(Object? text, int most) {
  if (text is! String) return '';
  final clean = text
      .replaceAll(
        RegExp(
          '[\u0000-\u001F\u007F-\u009F\u061C\u200B\u200C\u200E\u200F\u2028-\u202E'
          '\u2060-\u206F\uFEFF]',
        ),
        ' ',
      )
      .trim();
  return String.fromCharCodes(clean.runes.take(most));
}

/// Remembers the last [size] things seen.
final class LastSeen {
  LastSeen(this.size);

  final int size;
  final _seen = <String>{};

  /// Notes [thing]. False when it was already there.
  bool add(String thing) {
    if (!_seen.add(thing)) return false;
    if (_seen.length > size) _seen.remove(_seen.first);
    return true;
  }
}
