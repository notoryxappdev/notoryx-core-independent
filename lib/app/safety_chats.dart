/// Who a call for help goes to, as it is kept. A channel's place in a radio
/// can be given to another channel, so its key is kept beside the place:
/// `c:2@<key in hex>`. A person is known by their key anyway: `d:<key>`.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'channel_conflicts.dart';
import 'connection.dart';
import 'heard_twice.dart';
import 'notifications.dart' show ChatLink, chatLinkFor;

/// A channel by its key, in hex, and the name it had.
typedef NamedChannel = ({String key, String name});

/// [thread] with the [key] of the channel it is meant for.
String pinnedChat(String thread, String? key) =>
    key == null || !thread.startsWith('c:')
    ? threadOf(thread)
    : '${threadOf(thread)}@$key';

/// The place in the radio that [chat] had when it was kept.
String threadOf(String chat) => chat.split('@').first;

/// The key of the channel [chat], in hex. Null for a person, and for a
/// channel that wasn't known.
String? keyOf(String chat) => switch (chat.indexOf('@')) {
  -1 => null,
  final at => chat.substring(at + 1),
};

/// What tells [chat] from all others, wherever it is in a radio.
String whoIs(String chat) => keyOf(chat) ?? threadOf(chat);

/// Whether [a] and [b] are the same chat. One that was kept without a key,
/// as by a version before 61, goes by its place.
bool sameChat(String a, String b) => keyOf(a) == null || keyOf(b) == null
    ? threadOf(a) == threadOf(b)
    : whoIs(a) == whoIs(b);

/// [chats] without those that are the same one in another place.
List<String> eachOnce(Iterable<String> chats) {
  final seen = <String>{};
  return [
    for (final chat in chats)
      if (seen.add(whoIs(chat))) chat,
  ];
}

NamedChannel _named(String name, List<int> secret) =>
    (key: toHex(secret), name: name);

/// The channel that the radio [radioKey] has at [thread] now, which is the
/// one every page shows there.
Future<NamedChannel?> channelAt(
  MeshStore store,
  String radioKey,
  String thread,
) async {
  final c = (await store.channels(radioKey))
      .where((c) => Threads.channel(c.slot) == thread)
      .firstOrNull;
  return c == null ? null : _named(c.name, c.secret);
}

/// The channel that was meant with [thread] when it was kept without a key.
/// Where the radio has something else there now, and the person hasn't said
/// yet what to do, it is the one from before.
Future<NamedChannel?> channelMeantAt(
  MeshStore store,
  String radioKey,
  String thread,
) async {
  // In this order: a change is noted before the channels are stored.
  final now = await channelAt(store, radioKey, thread);
  final changed = decodeMismatches(await store.setting(mismatchKey(radioKey)));
  final before = changed
      .where((m) => Threads.channel(m.mine.slot) == thread)
      .firstOrNull;
  return before == null ? now : _named(before.mine.name, before.mine.secret);
}

/// [chat] with its key, if it was kept without one.
Future<String> withKey(MeshStore store, String? radioKey, String chat) async {
  if (radioKey == null || !chat.startsWith('c:') || keyOf(chat) != null) {
    return chat;
  }
  return pinnedChat(chat, (await channelMeantAt(store, radioKey, chat))?.key);
}

/// Where the radio [radioKey] has [chat] now, with its key, or null when it
/// doesn't have it.
Future<String?> chatOn(MeshStore store, String chat, String radioKey) async {
  if (!chat.startsWith('c:')) {
    return await store.contact(radioKey, chat.substring(2)) == null
        ? null
        : chat;
  }
  final key = keyOf(chat);
  if (key == null) return null;
  final saved = await store.channels(radioKey);
  final changed = decodeMismatches(await store.setting(mismatchKey(radioKey)));
  final slot = slotHolding(
    fromHex(key),
    saved: [for (final c in saved) (slot: c.slot, secret: c.secret)],
    mismatches: changed,
    first: int.tryParse(threadOf(chat).substring(2)),
  );
  return slot == null ? null : pinnedChat(Threads.channel(slot), key);
}

/// Which chat [message] came in, to hold against [whoIs].
Future<String> whoseChat(MeshStore store, Message message) async =>
    (message.kind == MessageKind.direct
            ? null
            : await channelAt(store, message.radioKey, message.thread))
        ?.key ??
    message.thread;

/// The chat to open for [chat], and its name. One that the radio
/// [radioKey] doesn't have any more goes by [name], and opens nothing.
Future<ChatLink> linkTo(
  MeshStore store,
  String radioKey,
  String chat, {
  String? name,
}) async {
  if (keyOf(chat) == null) return chatLinkFor(store, radioKey, chat);
  final there = await chatOn(store, chat, radioKey);
  return there == null
      ? (thread: '', title: name ?? threadOf(chat), isChannel: true)
      : chatLinkFor(store, radioKey, threadOf(there));
}

/// The key of the radio in use, or of the one that was in use last.
Future<String?> radioInUseOrLast(Ref ref) async {
  final now = ref.read(radioKeyProvider);
  if (now != null) return now;
  final last = await ref
      .read(storeProvider)
      .setting(ConnectionController.lastRadioSetting);
  return last == null ? null : (jsonDecode(last) as Map)['radioKey'] as String?;
}

/// Which of [channels] is [chat], or null when none is.
Channel? channelOf(Iterable<Channel> channels, String chat) {
  final key = keyOf(chat);
  if (key == null) {
    return channels
        .where((c) => Threads.channel(c.slot) == threadOf(chat))
        .firstOrNull;
  }
  final secret = fromHex(key);
  final same = channels.where((c) => sameSecret(c.secret, secret));
  return same
          .where((c) => Threads.channel(c.slot) == threadOf(chat))
          .firstOrNull ??
      same.firstOrNull;
}
