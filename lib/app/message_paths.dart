/// The ways each channel message reached this radio. The radio hands a
/// message over without saying who passed it on, so the packets it hears
/// are matched to the message by its time and sender.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/packet_header.dart';
import '../radio/protocol/region_scope.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';

/// How many messages' paths are kept for each radio, and the most ways kept
/// for one message.
const maxMessagesWithPaths = 300;
const maxPathsPerMessage = 12;

/// How long new paths are gathered before they're saved together.
const messagePathSaveDelay = Duration(seconds: 3);

const _setting = 'message_paths:';

/// One way a message came: the repeaters in order, the best signal this
/// radio heard it at in dB, and how often it came this way.
typedef MessagePath = ({List<String> hops, double snr, int count});

/// The key a channel message's paths are kept under. A fingerprint, so the
/// list doesn't say who wrote what.
String messagePathKey(int slot, int sentAt, String sender) => sha256
    .convert(utf8.encode('$slot|$sentAt|$sender'))
    .toString()
    .substring(0, 16);

/// [message]'s key, or null when it isn't a channel message. [radioName] is
/// what your own messages are signed with.
String? keyOfMessage(Message message, {required String radioName}) {
  if (message.kind != MessageKind.channel) return null;
  final slot = int.tryParse(message.thread.substring(2));
  if (slot == null) return null;
  final sender = message.outgoing ? radioName : message.senderName ?? '';
  return messagePathKey(slot, message.sentAt, sender);
}

/// What a packet says about a channel message, or null when it isn't one of
/// [channels] or didn't flood.
({String key, List<String> hops})? pathInPacket(
  Uint8List packet,
  Iterable<Channel> channels,
) {
  final header = PacketHeader.parse(packet);
  final hash = header?.channelHash;
  if (header == null ||
      hash == null ||
      (header.route != RouteKind.flood &&
          header.route != RouteKind.transportFlood)) {
    return null;
  }
  final payload = Uint8List.sublistView(
    packet,
    packet.length - header.payloadLength,
  );
  for (final c in channels) {
    if (sha256.convert(c.secret).bytes.first != hash) continue;
    final post = openChannelPost(payload, c.secret);
    if (post == null) continue;
    return (
      key: messagePathKey(c.slot, post.sentAt, post.sender),
      hops: header.hops,
    );
  }
  return null;
}

/// Adds a way heard to the [paths] of one message.
List<MessagePath> addPath(
  List<MessagePath> paths,
  List<String> hops,
  double snr, {
  int count = 1,
}) {
  final id = hops.join('>');
  final at = paths.indexWhere((p) => p.hops.join('>') == id);
  if (at < 0) {
    if (paths.length >= maxPathsPerMessage) return paths;
    return [...paths, (hops: hops, snr: snr, count: count)];
  }
  final old = paths[at];
  return [...paths]
    ..[at] = (
      hops: old.hops,
      snr: snr > old.snr ? snr : old.snr,
      count: old.count + count,
    );
}

Map<String, List<MessagePath>> _decode(String? raw) {
  if (raw == null) return const {};
  try {
    if (jsonDecode(raw) case final Map<String, Object?> json) {
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is List)
            key: [
              for (final p in value)
                if (p case [final String hops, final num snr, final int count])
                  (
                    hops: hops.isEmpty ? const [] : hops.split('>'),
                    snr: snr.toDouble(),
                    count: count,
                  ),
            ],
      };
    }
  } on FormatException {
    // Unreadable: start again.
  }
  return const {};
}

String _encode(Map<String, List<MessagePath>> all) => jsonEncode({
  for (final MapEntry(:key, :value) in all.entries)
    key: [
      for (final p in value) [p.hops.join('>'), p.snr, p.count],
    ],
});

/// Adds [heard] to what is kept for [radioKey], dropping the oldest
/// messages when there are too many.
Future<void> saveMessagePaths(
  MeshStore store,
  String radioKey,
  Map<String, List<MessagePath>> heard,
) => store.changeSetting('$_setting$radioKey', (raw) {
  final all = {..._decode(raw)};
  for (final MapEntry(:key, :value) in heard.entries) {
    var paths = all[key] ?? const <MessagePath>[];
    for (final p in value) {
      paths = addPath(paths, p.hops, p.snr, count: p.count);
    }
    all[key] = paths;
  }
  while (all.length > maxMessagesWithPaths) {
    all.remove(all.keys.first);
  }
  return _encode(all);
});

/// The ways messages came, by [messagePathKey].
final messagePathsProvider =
    StreamProvider.family<Map<String, List<MessagePath>>, String>(
      (ref, radioKey) => uncovered(
        ref,
        const {},
        () => ref
            .watch(storeProvider)
            .watchSettingsWithPrefix('$_setting$radioKey')
            .map((s) => _decode(s[''])),
      ),
    );

/// Notes the ways channel messages come while a radio is connected.
final messagePathRecorderProvider = Provider<void>((ref) {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) return;
  final store = ref.read(storeProvider);
  final log = ref.read(connectionLogProvider);
  final key = state.radio.key;
  var channels = const <Channel>[];
  var waiting = <String, List<MessagePath>>{};
  Timer? soon;

  Future<void> save() async {
    soon?.cancel();
    soon = null;
    if (waiting.isEmpty) return;
    final now = waiting;
    waiting = {};
    try {
      await saveMessagePaths(store, key, now);
    } on Object catch (e) {
      log.add('message paths: $e');
    }
  }

  final slots = store.watchChannels(key).listen((list) => channels = list);
  final heard = state.sync.heard.listen((rx) {
    final found = pathInPacket(rx.packet, channels);
    if (found == null) return;
    waiting[found.key] = addPath(
      waiting[found.key] ?? const [],
      found.hops,
      rx.snr,
    );
    soon ??= Timer(messagePathSaveDelay, () => unawaited(save()));
  });
  ref.onDispose(() {
    unawaited(slots.cancel());
    unawaited(heard.cancel());
    unawaited(save());
  });
});
