/// Messages saved to come back to: the list, finding one in it, the chat it
/// came from, and all of them as text.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart' show fromHex;
import 'connection.dart';
import 'cover_mode.dart';
import 'notifications.dart' show ChatLink;
import 'text_folding.dart';

/// The bookmarks made with a radio, the newest first.
final bookmarksProvider = StreamProvider.family<List<Bookmark>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchBookmarks(radioKey),
  ),
);

/// The chat [b] is from and who wrote it. In a chat with one person those
/// are often the same name, which is then given once.
String bookmarkSource(Bookmark b, AppLocalizations l10n) =>
    [b.title, if (b.author != b.title) b.author ?? l10n.youLabel].join(' · ');

/// Which chats the bookmarks shown are from.
enum BookmarkKind {
  all,
  direct,
  channel;

  /// Whether [b] is one of these.
  bool has(Bookmark b) => switch (this) {
    all => true,
    direct => !b.thread.startsWith('c:'),
    channel => b.thread.startsWith('c:'),
  };
}

/// The [bookmarks] that have every word of [query] in their text, writer or
/// chat.
List<Bookmark> findBookmarks(
  List<Bookmark> bookmarks,
  String query,
  AppLocalizations l10n,
) {
  final words = foldText(query).split(' ');
  return [
    for (final b in bookmarks)
      if (words.every(
        foldText('${bookmarkSource(b, l10n)} ${b.body}').contains,
      ))
        b,
  ];
}

/// [bookmarks] as text to paste somewhere else, the oldest first.
String bookmarksAsText(List<Bookmark> bookmarks, AppLocalizations l10n) => [
  for (final b in bookmarks.reversed)
    '${_dateAndTime(b.sentAt)} · ${bookmarkSource(b, l10n)}\n${b.body}',
].join('\n\n');

/// 2026-12-30 14:05, which reads the same in every language.
String _dateAndTime(int unixSeconds) =>
    DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000)
        .toString()
        .substring(0, 16);

/// The chat [b] was saved from, or null when its radio no longer has it.
Future<ChatLink?> chatOfBookmark(MeshStore store, Bookmark b) async {
  if (b.thread.startsWith('c:')) {
    // The channel may have moved to another slot since, and another channel
    // taken its old one, so the name decides.
    final channels = await store.watchChannels(b.radioKey).first;
    final named = channels.where((c) => c.name == b.title);
    final channel =
        named.where((c) => Threads.channel(c.slot) == b.thread).firstOrNull ??
        named.firstOrNull;
    if (channel == null) return null;
    return (
      thread: Threads.channel(channel.slot),
      title: channel.name,
      isChannel: true,
    );
  }
  final contact = await store.contactByPrefix(
    b.radioKey,
    fromHex(b.thread.substring(2)),
  );
  // Someone who isn't a contact any more keeps their chat while it has
  // messages in it.
  final chats = await store.watchConversations(b.radioKey).first;
  if (chats.any((m) => m.thread == b.thread)) {
    return (
      thread: b.thread,
      title: contact?.name ?? b.title,
      isChannel: false,
    );
  }
  if (contact == null) return null;
  return (
    thread: Threads.direct(contact.publicKey),
    title: contact.name,
    isChannel: false,
  );
}
