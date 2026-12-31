/// Opt-in network stats: what the radio hears, added up into one small
/// summary every few minutes for the live network numbers on
/// meshmayhem.org. This file does the adding up and has no storage or
/// network of its own; network_stats_sharing.dart switches it on and off.
///
/// A summary holds a packet count, the best signal, the most hops and a
/// short scrambled ID for each node whose advert was heard. It never holds
/// message text, names, keys, locations or anything about this radio.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import '../radio/radio.dart';

/// Where summaries go.
const networkStatsUrl = 'https://sentinel.meshmayhem.org/_api/public/telemetry';

/// This app's network, as the server names it.
const networkStatsNetwork = 'meshcore';

/// How long after the first packet a summary is sent.
const networkStatsEvery = Duration(minutes: 5);

/// The most the server takes in one summary.
const networkStatsMaxPackets = 5000;
const networkStatsMaxNodes = 200;

/// A node already reported is left out for this long, so a busy mesh
/// doesn't send every node in every summary.
const networkStatsNodeResend = Duration(hours: 6);

/// The most unsent node IDs kept while summaries can't be sent.
const networkStatsMaxWaiting = 2000;

/// The parts of a heard packet a summary needs.
typedef HeardPacket = ({PayloadKind kind, int? hops, Uint8List payload});

/// Reads [raw] as the radio hands it over: header byte, four transport
/// bytes on transport routes, path length, path, payload. Null if it is
/// too short to be a packet.
///
/// [HeardPacket.hops] is how many repeaters passed a flood on so far. It is
/// null for direct routes, whose path is the way still to go, and when the
/// path length is the "unknown" value 0xFF (the payload is then empty,
/// since nothing says where it starts).
HeardPacket? readHeard(Uint8List raw) {
  if (raw.length < 2) return null;
  final route = RouteKind.values[raw[0] & 0x03];
  final kind = PayloadKind.fromValue((raw[0] >> 2) & 0x0F);
  final transport =
      route == RouteKind.transportFlood || route == RouteKind.transportDirect;
  var i = transport ? 5 : 1;
  if (i >= raw.length) return null;
  final pathLength = raw[i++];
  if (pathLength == 0xFF) {
    return (kind: kind, hops: null, payload: Uint8List(0));
  }
  final hops = pathLength & 0x3F;
  i += hops * ((pathLength >> 6) + 1);
  if (i > raw.length) return null;
  final flood = route == RouteKind.flood || route == RouteKind.transportFlood;
  return (
    kind: kind,
    hops: flood ? hops : null,
    payload: Uint8List.sublistView(raw, i),
  );
}

/// The sender's public key (64 lowercase hex characters) when [packet] is
/// an advert. No other packet a summary uses carries its sender's key.
String? advertKeyOf(HeardPacket packet) =>
    packet.kind == PayloadKind.advert && packet.payload.length >= 32
    ? toHex(Uint8List.sublistView(packet.payload, 0, 32))
    : null;

/// The short scrambled ID a node is counted under: the first 8 hex
/// characters of SHA-256 over its public key written as lowercase hex.
String networkNodeHash(String keyHex) => sha256
    .convert(utf8.encode(keyHex.toLowerCase()))
    .toString()
    .substring(0, 8);

/// What is known about the connected radio, used only to leave its own
/// packets out of the count. None of it is sent.
class OwnRadio {
  const OwnRadio({
    required this.key,
    this.name = '',
    this.channelSecrets = const [],
  });

  /// Public key, 64 hex characters.
  final String key;
  final String name;

  /// The keys of the channels this radio is in.
  final List<Uint8List> channelSecrets;
}

/// Whether [packet] looks like [own]'s traffic coming back from a
/// repeater: its advert, a login it sent, a direct packet from its
/// one-byte ID, or a channel post under its name. The one-byte ID can
/// match other nodes too, which errs toward counting less.
bool isOwnPacket(HeardPacket packet, OwnRadio own) {
  final key = own.key.toLowerCase();
  if (key.length < 2) return false;
  final payload = packet.payload;
  switch (packet.kind) {
    case PayloadKind.advert:
      return advertKeyOf(packet) == key;
    case PayloadKind.anonRequest:
      // Destination ID, then the sender's full key.
      return payload.length >= 33 && toHex(payload.sublist(1, 33)) == key;
    case PayloadKind.text ||
        PayloadKind.request ||
        PayloadKind.response ||
        PayloadKind.path:
      // Destination ID, then the sender's ID.
      return payload.length >= 2 &&
          payload[1] == int.parse(key.substring(0, 2), radix: 16);
    case PayloadKind.groupText:
      final name = own.name.trim();
      if (name.isEmpty || payload.isEmpty) return false;
      for (final secret in own.channelSecrets) {
        if (secret.length < 16) continue;
        if (sha256.convert(secret).bytes.first != payload[0]) continue;
        if (_postStart(payload, secret).startsWith('$name: ')) return true;
      }
      return false;
    default:
      return false;
  }
}

/// Data in one of [own]'s channels, such as a photo or a signature. It
/// doesn't say who sent it, so it may be the person's own.
bool _isDataInOwnChannel(HeardPacket packet, OwnRadio own) =>
    packet.kind == PayloadKind.groupData &&
    packet.payload.isNotEmpty &&
    own.channelSecrets.any(
      (secret) => sha256.convert(secret).bytes.first == packet.payload.first,
    );

/// The start of the text in channel post [payload] (channel ID, 2-byte
/// check, then AES blocks holding a time, a flags byte and "name: text"),
/// read with [secret]. Rubbish if the secret is the wrong one.
String _postStart(Uint8List payload, Uint8List secret) {
  final aes = AESEngine()
    ..init(false, KeyParameter(Uint8List.sublistView(secret, 0, 16)));
  final blocks = ((payload.length - 3) ~/ 16).clamp(0, 3);
  final plain = Uint8List(blocks * 16);
  for (var b = 0; b < blocks; b++) {
    aes.processBlock(payload, 3 + b * 16, plain, b * 16);
  }
  if (plain.length <= 5) return '';
  return utf8.decode(Uint8List.sublistView(plain, 5), allowMalformed: true);
}

/// Sends one summary. True when the server took it.
typedef NetworkStatsPost = Future<bool> Function(Map<String, Object?> summary);

/// Adds up what the radio hears and sends a summary [every] so often,
/// counted from the first packet after the last one. Nothing is sent while
/// nothing is heard.
///
/// One of these exists only while sharing is switched on; [close] drops
/// everything it holds.
class NetworkStatsSharer {
  NetworkStatsSharer({
    required this._post,
    DateTime Function()? clock,
    this.every = networkStatsEvery,
  }) : _clock = clock ?? DateTime.now;

  final NetworkStatsPost _post;
  final DateTime Function() _clock;
  final Duration every;

  /// The connected radio, so its own packets are left out.
  OwnRadio? own;

  int _packets = 0;
  double? _bestSnr;
  int? _maxHops;

  /// Node IDs heard and not yet sent, oldest first.
  final _waiting = <String>{};

  /// When each node ID was last sent.
  final _reported = <String, DateTime>{};
  Timer? _timer;
  bool _closed = false;

  /// Notes one packet the radio heard, with its signal-to-noise in dB.
  void heard(Uint8List raw, double snr) {
    if (_closed) return;
    final packet = readHeard(raw);
    final own = this.own;
    if (packet != null && own != null) {
      if (isOwnPacket(packet, own) || _isDataInOwnChannel(packet, own)) return;
    }
    _packets++;
    if (snr.isFinite && (_bestSnr == null || snr > _bestSnr!)) _bestSnr = snr;
    final hops = packet?.hops;
    if (hops != null && (_maxHops == null || hops > _maxHops!)) {
      _maxHops = hops;
    }
    final key = packet == null ? null : advertKeyOf(packet);
    if (key != null) _noteNode(networkNodeHash(key));
    _timer ??= Timer(every, () => unawaited(send()));
  }

  void _noteNode(String id) {
    if (_waiting.length >= networkStatsMaxWaiting) return;
    final sent = _reported[id];
    if (sent != null && _clock().difference(sent) < networkStatsNodeResend) {
      return;
    }
    _waiting.add(id);
  }

  /// Sends what was heard since the last summary, if anything was. A send
  /// that fails loses its counts; its node IDs wait for the next summary.
  Future<void> send() async {
    _timer?.cancel();
    _timer = null;
    if (_closed || _packets == 0) return;
    final nodes = _waiting.take(networkStatsMaxNodes).toList();
    _waiting.removeAll(nodes);
    final summary = <String, Object?>{
      'network': networkStatsNetwork,
      'packets': _packets.clamp(1, networkStatsMaxPackets),
      'bestSnrDb': ?_bestSnr?.clamp(-60, 60),
      'maxHops': ?_maxHops?.clamp(0, 64),
      'nodes': nodes,
    };
    _packets = 0;
    _bestSnr = null;
    _maxHops = null;

    var ok = false;
    try {
      ok = await _post(summary);
    } on Object {
      // Counted as a failed send.
    }
    if (_closed) return;
    final now = _clock();
    _reported.removeWhere(
      (_, at) => now.difference(at) >= networkStatsNodeResend,
    );
    if (ok) {
      for (final id in nodes) {
        _reported[id] = now;
      }
      // Heard again while the summary was on its way: already sent.
      _waiting.removeAll(nodes);
    } else {
      for (final id in nodes) {
        if (_waiting.length >= networkStatsMaxWaiting) break;
        _waiting.add(id);
      }
    }
  }

  /// Stops and forgets everything not yet sent.
  void close() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _packets = 0;
    _bestSnr = null;
    _maxHops = null;
    _waiting.clear();
    _reported.clear();
  }
}
