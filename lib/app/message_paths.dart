/// The ways each channel message reached this radio, and for your own posts
/// the ways they came back. The radio hands a
/// message over without saying who passed it on, so the packets it hears
/// are matched to the message by its time and sender.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/colour_photo.dart' show anyPhotoIdIn;
import '../radio/protocol/region_scope.dart';
import '../radio/radio.dart';
import 'advert_reach.dart' show advertListenTime;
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

/// The key your own post is kept under, whatever your radio is called now or
/// was called then. Its words keep two posts in the same second apart.
String ownPostKey(int slot, int sentAt, String body) => sha256
    .convert(utf8.encode('own|$slot|$sentAt|$body'))
    .toString()
    .substring(0, 16);

/// Whether [heard], a name and the words in one text, says [body]. The name
/// can hold a colon and a space too, so each place it could end is tried.
bool heardSays(String heard, String body) {
  final words = body.trimRight();
  for (
    var at = heard.indexOf(': ');
    at >= 0;
    at = heard.indexOf(': ', at + 1)
  ) {
    final rest = heard.substring(at + 2);
    if ((smazUnwrap(rest) ?? rest).trimRight() == words) return true;
  }
  return false;
}

/// How long to listen after a post went out before it can be said that
/// nobody was heard passing it on.
const passedOnListenTime = advertListenTime;

/// What is known about a post of your own after sending it.
enum AfterSending {
  /// The radio stayed connected and listened for [passedOnListenTime].
  listened,

  /// It was limited to an area, and what those look like when they are
  /// passed on isn't known.
  area,
}

/// Every copy heard of one channel message.
final class MessageCopies {
  const MessageCopies({
    this.ways = const [],
    this.relayed = 0,
    this.packetId,
    this.after,
  });

  /// Up to [maxPathsPerMessage] ways it came.
  final List<MessagePath> ways;

  /// How many copies came through a repeater, also those that came a way
  /// there was no room for.
  final int relayed;

  /// What an analyzer server knows the message by, in lower case hex.
  final String? packetId;
  final AfterSending? after;

  /// These and [more]. The first ID stays: another one can only be a clash.
  MessageCopies plus(MessageCopies more) {
    var all = ways;
    for (final p in more.ways) {
      all = addPath(all, p.hops, p.snr, count: p.count);
    }
    return MessageCopies(
      ways: all,
      relayed: relayed + more.relayed,
      packetId: packetId ?? more.packetId,
      // Once it was limited to an area, hearing nobody says nothing.
      after: after == AfterSending.area ? after : more.after ?? after,
    );
  }
}

int _relayedIn(Iterable<MessagePath> ways) =>
    ways.fold(0, (sum, p) => p.hops.isEmpty ? sum : sum + p.count);

/// [message]'s copies among [all], or null when none are kept. [radioName]
/// finds your posts from before they had a key of their own.
MessageCopies? copiesOf(
  Message message,
  Map<String, MessageCopies> all, {
  required String radioName,
}) {
  if (message.kind != MessageKind.channel) return null;
  final slot = int.tryParse(message.thread.substring(2));
  final own = message.outgoing && slot != null
      ? all[ownPostKey(slot, message.sentAt, message.body)]
      : null;
  return own ?? all[keyOfMessage(message, radioName: radioName)];
}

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
({String key, List<String> hops, int slot, int sentAt, String text, String id})?
pathInPacket(Uint8List packet, Iterable<Channel> channels) {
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
      slot: c.slot,
      sentAt: post.sentAt,
      text: post.text,
      id: packetIdOf(header.payload.value, payload),
    );
  }
  return null;
}

/// A packet's own mark, the same for every copy of it however it came: the
/// first 8 bytes of a hash over its kind and its [payload], in hex.
String packetIdOf(int kind, List<int> payload) =>
    sha256.convert([kind, ...payload]).toString().substring(0, 16);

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

/// A message's ways as lists, then what else is known of it as a map, which
/// earlier versions skip.
Map<String, MessageCopies> _decode(String? raw) {
  if (raw == null) return const {};
  try {
    if (jsonDecode(raw) case final Map<String, Object?> json) {
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is List<Object?>) key: _decodeOne(value),
      };
    }
  } on FormatException {
    // Unreadable: start again.
  }
  return const {};
}

MessageCopies _decodeOne(List<Object?> list) {
  final ways = <MessagePath>[
    for (final p in list)
      if (p case [final String hops, final num snr, final int count])
        (
          hops: hops.isEmpty ? const [] : hops.split('>'),
          snr: snr.toDouble(),
          count: count,
        ),
  ];
  final more = list.whereType<Map<String, Object?>>().firstOrNull ?? const {};
  final relayed = more['n'];
  final id = more['id'];
  return MessageCopies(
    ways: ways,
    relayed: relayed is int ? relayed : _relayedIn(ways),
    packetId: id is String && _packetId.hasMatch(id) ? id : null,
    after: AfterSending.values.asNameMap()[more['after']],
  );
}

final _packetId = RegExp(r'^[0-9a-f]{16}$');

String _encode(Map<String, MessageCopies> all) => jsonEncode({
  for (final MapEntry(:key, :value) in all.entries)
    key: [
      for (final p in value.ways) [p.hops.join('>'), p.snr, p.count],
      if ({
            // Only when the ways don't say it already.
            if (value.relayed != _relayedIn(value.ways)) 'n': value.relayed,
            'id': ?value.packetId,
            'after': ?value.after?.name,
          }
          case final more when more.isNotEmpty)
        more,
    ],
});

/// Adds the ways in [heard] to what is kept for [radioKey].
Future<void> saveMessagePaths(
  MeshStore store,
  String radioKey,
  Map<String, List<MessagePath>> heard,
) => saveMessageCopies(store, radioKey, {
  for (final MapEntry(:key, :value) in heard.entries)
    key: MessageCopies(ways: value, relayed: _relayedIn(value)),
});

/// Adds [heard] to what is kept for [radioKey], dropping the oldest
/// messages when there are too many.
Future<void> saveMessageCopies(
  MeshStore store,
  String radioKey,
  Map<String, MessageCopies> heard,
) => store.changeSetting('$_setting$radioKey', (raw) {
  final all = {..._decode(raw)};
  for (final MapEntry(:key, :value) in heard.entries) {
    all[key] = (all[key] ?? const MessageCopies()).plus(value);
  }
  while (all.length > maxMessagesWithPaths) {
    all.remove(all.keys.first);
  }
  return _encode(all);
});

/// What is kept for [radioKey] now.
Future<Map<String, MessageCopies>> readMessageCopies(
  MeshStore store,
  String radioKey,
) async => _decode(await store.setting('$_setting$radioKey'));

/// Every copy heard of each message, by [ownPostKey] or [messagePathKey].
final messageCopiesProvider =
    StreamProvider.family<Map<String, MessageCopies>, String>(
      (ref, radioKey) => uncovered(
        ref,
        const {},
        () => ref
            .watch(storeProvider)
            .watchSettingsWithPrefix('$_setting$radioKey')
            .map((s) => _decode(s[''])),
      ),
    );

/// Notes the ways channel messages come while a radio is connected, and for
/// your own posts whether it listened long enough after sending them.
final messagePathRecorderProvider = Provider<void>((ref) {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) return;
  final store = ref.read(storeProvider);
  final log = ref.read(connectionLogProvider);
  final sync = state.sync;
  final key = state.radio.key;
  var channels = const <Channel>[];
  var waiting = <String, MessageCopies>{};
  Timer? soon;
  var over = false;

  Future<void> save() async {
    soon?.cancel();
    soon = null;
    if (waiting.isEmpty) return;
    final now = waiting;
    waiting = {};
    try {
      await saveMessageCopies(store, key, now);
    } on Object catch (e) {
      log.add('message paths: $e');
    }
  }

  void note(String key, MessageCopies copies) {
    waiting[key] = (waiting[key] ?? const MessageCopies()).plus(copies);
    if (over) {
      unawaited(save());
    } else {
      soon ??= Timer(messagePathSaveDelay, () => unawaited(save()));
    }
  }

  Future<void> hear(RxLog rx) async {
    final found = pathInPacket(rx.packet, channels);
    if (found == null) return;
    // By what was sent, not by the name: that can have changed since, and
    // someone else can have the same.
    String? own;
    try {
      own = (await store.ownPostsAt(
        key,
        found.slot,
        found.sentAt,
      )).where((m) => heardSays(found.text, m.body)).firstOrNull?.body;
    } on Object catch (e) {
      log.add('message paths: $e');
    }
    note(
      own == null ? found.key : ownPostKey(found.slot, found.sentAt, own),
      MessageCopies(
        ways: [(hops: found.hops, snr: rx.snr, count: 1)],
        relayed: found.hops.isEmpty ? 0 : 1,
        packetId: found.id,
      ),
    );
  }

  final slots = store.watchChannels(key).listen((list) => channels = list);
  final heard = sync.heard.listen((rx) => unawaited(hear(rx)));

  // Your posts that went out just now, each with the time it still listens.
  // Going by the moment of sending and not by what the chats hold: deleting
  // there would bring up older ones.
  final listening = <int, Timer>{};
  var awayTimes = 0;

  Future<void> listenFor(({int id, bool inArea}) post) async {
    final before = awayTimes;
    final Message? m;
    try {
      m = await store.message(post.id);
    } on Object catch (e) {
      return log.add('message paths: $e');
    }
    if (m == null || anyPhotoIdIn(m.body) != null) return;
    final slot = int.tryParse(m.thread.substring(2));
    if (slot == null) return;
    final id = ownPostKey(slot, m.sentAt, m.body);
    if (post.inArea) {
      return note(id, const MessageCopies(after: AfterSending.area));
    }
    if (over || awayTimes != before) return;
    listening[post.id]?.cancel();
    listening[post.id] = Timer(passedOnListenTime, () {
      listening.remove(post.id);
      note(id, const MessageCopies(after: AfterSending.listened));
    });
  }

  final sent = sync.posted.listen((post) => unawaited(listenFor(post)));
  // On another network it hears nothing of this one.
  final away = sync.session.awayChanges.listen((_) {
    awayTimes++;
    for (final t in listening.values) {
      t.cancel();
    }
    listening.clear();
  });
  ref.onDispose(() {
    over = true;
    for (final t in listening.values) {
      t.cancel();
    }
    unawaited(slots.cancel());
    unawaited(heard.cancel());
    unawaited(sent.cancel());
    unawaited(away.cancel());
    unawaited(save());
  });
});
