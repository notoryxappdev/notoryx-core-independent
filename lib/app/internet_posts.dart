/// Channel posts that came in through an MQTT server instead of the radio.
///
/// They are kept apart from the real messages on purpose. The chat shows
/// them in between, marked, and that is all: whatever watches messages
/// (alerts, unread counts, bots, check-ins, SOS, search) never sees them,
/// and nothing here can send. Whoever knows a channel's key can post one,
/// under any name.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pointycastle/export.dart' show AESEngine, KeyParameter;

import '../data/data.dart';
import '../radio/radio.dart';
import 'channel_cleanup.dart' show channelKeepDaysSetting;
import 'connection.dart';
import 'cover_mode.dart';
import 'message_filters.dart' show FilterSetup, filterSetupProvider;
import 'mqtt_packets.dart' show tidyStranger;
import 'network_stats_share.dart' show HeardPacket;
import 'reactions.dart' show ChatItem;
import 'spam_crowd.dart';
import 'spam_filter.dart' show RepeatFinder;

/// The most of these kept for one radio, and for how long.
const internetPostsMax = 300;
const internetPostsKeep = Duration(days: 14);

String _setting(String radioKey) => 'inetposts:$radioKey';

/// The most a packet can carry, in bytes. A server can claim anything.
const _maxPayload = 255;

/// The most a compressed post may come to, in bytes.
const _maxExpanded = 1024;

/// What a post says, from [raw] as it was on the air: expanded when it was
/// compressed, as the radio's own copy is, and only then tidied and cut.
String _bodyOf(String raw) =>
    tidyStranger(smazUnwrap(raw, maxBytes: _maxExpanded) ?? raw, 200);

/// A channel post heard over the internet.
final class InternetPost {
  const InternetPost({
    required this.channel,
    required this.sender,
    required this.body,
    required this.sentAt,
    required this.gotAt,
  });

  /// Which channel, by [channelMark]: a slot can be given to another one.
  final String channel;

  /// The name it was posted under. Not proven.
  final String sender;
  final String body;

  /// When it was sent by the sender's clock, and when this phone got it, in
  /// Unix seconds.
  final int sentAt;
  final int gotAt;

  Map<String, Object> toJson() => {
    'c': channel,
    's': sender,
    'b': body,
    't': sentAt,
    'g': gotAt,
  };

  static InternetPost? fromJson(Object? j) => switch (j) {
    {
      'c': final String channel,
      's': final String sender,
      'b': final String body,
      't': final int sentAt,
      'g': final int gotAt,
    } =>
      InternetPost(
        channel: channel,
        sender: sender,
        // Earlier versions kept a compressed post as it came.
        body: _bodyOf(body),
        sentAt: sentAt,
        gotAt: gotAt,
      ),
    _ => null,
  };

  /// Whether this is the copy of [m] that came over the internet.
  bool isCopyOf(Message m) =>
      sentAt == m.sentAt && body == tidyStranger(m.body, 200);

  bool same(InternetPost o) =>
      channel == o.channel &&
      sentAt == o.sentAt &&
      sender == o.sender &&
      body == o.body;
}

/// A channel's mark: tells channels apart without giving the key away.
String channelMark(List<int> secret) =>
    toHex(sha256.convert([...utf8.encode('internet post'), ...secret]).bytes)
        .substring(0, 16);

/// Opens a channel post with [secret]. Null when it was made with another
/// key, was changed on the way, or isn't a plain post with a name.
({String sender, String body, int sentAt})? openInternetPost(
  Uint8List payload,
  Uint8List secret,
) {
  // Channel ID, a 2 byte check, then whole blocks.
  final size = payload.length - 3;
  if (secret.length < 16 || size < 16 || size % 16 != 0) return null;
  if (payload.length > _maxPayload) return null;
  if (payload[0] != sha256.convert(secret).bytes.first) return null;
  final cipher = Uint8List.sublistView(payload, 3);
  final check = Hmac(sha256, secret).convert(cipher).bytes;
  if (check[0] != payload[1] || check[1] != payload[2]) return null;
  final aes = AESEngine()
    ..init(false, KeyParameter(Uint8List.sublistView(secret, 0, 16)));
  final plain = Uint8List(size);
  for (var i = 0; i < size; i += 16) {
    aes.processBlock(cipher, i, plain, i);
  }
  if (plain[4] >> 2 != 0) return null;
  var end = plain.length;
  while (end > 5 && plain[end - 1] == 0) {
    end--;
  }
  final String text;
  try {
    text = utf8.decode(plain.sublist(5, end));
  } on FormatException {
    return null;
  }
  final colon = text.indexOf(': ');
  if (colon < 1) return null;
  final sender = tidyStranger(text.substring(0, colon), 32);
  final body = _bodyOf(text.substring(colon + 2));
  if (sender.isEmpty || body.isEmpty) return null;
  return (
    sender: sender,
    body: body,
    sentAt: ByteData.sublistView(plain).getUint32(0, Endian.little),
  );
}

List<InternetPost> _decode(String? raw) {
  if (raw == null) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List<Object?>) return const [];
    return [for (final j in list) ?InternetPost.fromJson(j)];
  } on FormatException {
    return const [];
  }
}

/// The posts heard over the internet for a radio's channels, the oldest
/// first. None while the cover is up.
final internetPostsProvider = StreamProvider.family<List<InternetPost>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(_setting(radioKey))
        .map((s) => s[''])
        .distinct()
        .map(_decode),
  ),
);

/// The same without the posts the person's filters hide, by the rules that
/// hide channel posts the radio heard. None until the filters are read.
final filteredInternetPostsProvider =
    Provider.family<List<InternetPost>, String>((ref, radioKey) {
      final posts = ref.watch(internetPostsProvider(radioKey)).value;
      final filters = ref.watch(filterSetupProvider).value;
      if (posts == null || filters == null) return const [];
      return internetPostsPassing(
        posts,
        filters,
        myName: ref.watch(radioNameProvider),
      );
    });

/// Those of [posts], the oldest first, that [filters] don't hide.
List<InternetPost> internetPostsPassing(
  List<InternetPost> posts,
  FilterSetup filters, {
  String? myName,
}) {
  if (filters.hidesNothing) return posts;
  final seen = RepeatFinder(myName: myName, copies: filters.copies);
  final crowd = CrowdFinder(myName: myName);
  return [
    for (final p in posts)
      if (filters.verdictOn(
            p.body,
            sender: p.sender,
            myName: myName,
            channel: p.channel,
            isCrowd:
                filters.crowds &&
                crowd.isCrowdPost(
                  thread: p.channel,
                  sender: p.sender,
                  body: p.body,
                  storedAt: p.gotAt * 1000,
                  sentAt: p.sentAt,
                ),
            isRepeat:
                filters.repeats &&
                seen.isRepeatPost(
                  thread: p.channel,
                  sender: p.sender,
                  body: p.body,
                  storedAt: p.gotAt * 1000,
                  sentAt: p.sentAt,
                ),
          ) ==
          null)
        p,
  ];
}

/// Forgets the posts of [radioKey] that [which] says yes to, or all.
Future<void> forgetInternetPosts(
  MeshStore store,
  String radioKey, {
  bool Function(InternetPost post)? which,
}) => store.changeSetting(_setting(radioKey), (now) {
  final left = [
    if (which != null)
      for (final p in _decode(now))
        if (!which(p)) p,
  ];
  return left.isEmpty ? null : jsonEncode([for (final p in left) p.toJson()]);
});

/// The oldest time, in Unix seconds, a post may be from to be kept: no longer
/// ago than the person keeps channel messages.
Future<int> _oldest(MeshStore store, DateTime now) async {
  final days = int.tryParse(await store.setting(channelKeepDaysSetting) ?? '');
  final keep = days != null && days > 0 && days < internetPostsKeep.inDays
      ? Duration(days: days)
      : internetPostsKeep;
  return now.subtract(keep).millisecondsSinceEpoch ~/ 1000;
}

/// Forgets the posts, for every radio, that have been kept long enough.
Future<void> forgetOldInternetPosts(MeshStore store, DateTime now) async {
  final from = await _oldest(store, now);
  final radios = await store.watchSettingsWithPrefix(_setting('')).first;
  for (final MapEntry(:key, :value) in radios.entries) {
    if (_decode(value).any((p) => p.gotAt < from)) {
      await forgetInternetPosts(store, key, which: (p) => p.gotAt < from);
    }
  }
}

/// [all] by the time they came, without the oldest when there are too many.
/// The channel with the most gives them up, so a busy one can't push out
/// the others.
List<InternetPost> _thinned(List<InternetPost> all) {
  // Equal times keep their order.
  final sorted = all.indexed.toList()
    ..sort((a, b) {
      final byTime = a.$2.gotAt.compareTo(b.$2.gotAt);
      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    });
  final left = [for (final (_, p) in sorted) p];
  final count = <String, int>{};
  for (final p in left) {
    count[p.channel] = (count[p.channel] ?? 0) + 1;
  }
  while (left.length > internetPostsMax) {
    final fullest = count.entries.reduce((a, b) => b.value > a.value ? b : a);
    left.removeAt(left.indexWhere((p) => p.channel == fullest.key));
    count[fullest.key] = fullest.value - 1;
  }
  return left;
}

/// Takes in channel posts from a server and keeps the ones this radio has
/// the key for.
final class InternetPostKeeper {
  InternetPostKeeper({
    required this.store,
    required this.radioKey,
    required this.clock,
    this.saveAfter = const Duration(seconds: 2),
    this.leaveOut,
  });

  final MeshStore store;
  final String radioKey;
  final DateTime Function() clock;

  /// Posts are saved together this long after the first of them.
  final Duration saveAfter;

  /// The settings that say which posts must not be kept, and how to tell
  /// from what they hold. Asked while saving, so that nothing the person
  /// removed a moment ago comes back.
  final ({
    List<String> settings,
    bool Function(InternetPost post) Function(List<String?> values) reads,
  })?
  leaveOut;

  /// The radio's channels.
  List<Channel> channels = const [];
  final _new = <InternetPost>[];
  Timer? _timer;

  /// Notes [packet] if it is a post in one of the channels. Says whether it
  /// was. [at] is when it was heard, for one from a while ago. One that
  /// [skip] says yes to isn't kept.
  bool heard(
    HeardPacket packet, {
    DateTime? at,
    bool Function(InternetPost post)? skip,
  }) {
    if (packet.kind != PayloadKind.groupText) return false;
    for (final c in channels) {
      final opened = openInternetPost(packet.payload, c.secret);
      if (opened == null) continue;
      final post = InternetPost(
        channel: channelMark(c.secret),
        sender: opened.sender,
        body: opened.body,
        sentAt: opened.sentAt,
        gotAt: (at ?? clock()).millisecondsSinceEpoch ~/ 1000,
      );
      if (skip?.call(post) ?? false) return true;
      _new.add(post);
      if (_new.length > internetPostsMax) _new.removeAt(0);
      _timer ??= Timer(saveAfter, () => unawaited(save()));
      return true;
    }
    return false;
  }

  /// Saves what is waiting.
  Future<void> save() async {
    _timer?.cancel();
    _timer = null;
    if (_new.isEmpty) return;
    final fresh = [..._new];
    _new.clear();
    final from = await _oldest(store, clock());
    await store.changeSettingBy(_setting(radioKey), [...?leaveOut?.settings], (
      now,
      values,
    ) {
      final gone = leaveOut?.reads(values);
      final all = [
        for (final p in _decode(now))
          if (p.gotAt >= from) p,
      ];
      for (final p in fresh) {
        if (gone?.call(p) ?? false) continue;
        if (!all.any(p.same)) all.add(p);
      }
      return jsonEncode([for (final p in _thinned(all)) p.toJson()]);
    });
  }

  /// Saves what is waiting and stops.
  Future<void> close() => save();
}

/// The [posts] of one channel to show among [messages], the oldest first.
/// One that the radio heard too, or that the person sent, is left out: the
/// real message is there. So is one from a name in [blocked], or one that
/// [hidesName] says yes to.
List<InternetPost> internetPostsToShow(
  List<InternetPost> posts,
  Iterable<Message> messages, {
  required String channel,
  Set<String> blocked = const {},
  bool Function(String name)? hidesName,
}) {
  final heard = {
    for (final m in messages) '${m.sentAt} ${tidyStranger(m.body, 200)}',
  };
  return [
    for (final p in posts)
      if (p.channel == channel &&
          !blocked.contains(p.sender) &&
          !(hidesName?.call(p.sender) ?? false) &&
          !heard.contains('${p.sentAt} ${p.body}'))
        p,
  ]..sort((a, b) => a.gotAt.compareTo(b.gotAt));
}

/// A chat's [items] with [posts] between them by the time they came, the
/// oldest first. With older messages still to load, posts from before the
/// oldest one here wait for those.
List<Object> withInternetPosts(
  List<ChatItem> items,
  List<InternetPost> posts, {
  required bool hasOlder,
}) {
  if (posts.isEmpty) return items;
  final rows = <Object>[];
  var next = 0;
  for (final (i, item) in items.indexed) {
    while (next < posts.length &&
        posts[next].gotAt * 1000 < item.message.storedAt) {
      if (i > 0 || !hasOlder) rows.add(posts[next]);
      next++;
    }
    rows.add(item);
  }
  return rows..addAll(posts.skip(next));
}
