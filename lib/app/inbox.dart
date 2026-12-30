/// The order and filters of the Chats list, and the chats pinned to its top.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

/// Which chats the list shows.
enum InboxFilter { all, unread, direct, channels }

/// One chat in the list: a channel, or a person.
class InboxEntry {
  const InboxEntry({
    required this.thread,
    required this.title,
    this.channel,
    this.latest,
    this.unread = 0,
    this.alerts = ChatAlerts.all,
    this.pinned = false,
    this.draft,
  });

  final String thread;
  final String title;

  /// The channel, or null for a direct chat.
  final Channel? channel;
  final Message? latest;
  final int unread;

  /// Which of its messages notify.
  final ChatAlerts alerts;
  final bool pinned;

  /// Unsent text left in the chat.
  final String? draft;

  bool get isChannel => channel != null;

  /// Whether it asks for attention: a quieter chat never does.
  bool get wantsReading => unread > 0 && alerts == ChatAlerts.all;

  bool passes(InboxFilter filter) => switch (filter) {
    InboxFilter.all => true,
    InboxFilter.unread => wantsReading,
    InboxFilter.direct => !isChannel,
    InboxFilter.channels => isChannel,
  };
}

/// [entries] that pass [filter] and whose title holds [query], pinned ones
/// first and then newest first. Chats with no messages yet come last, in
/// the order given.
List<InboxEntry> arrangeInbox(
  Iterable<InboxEntry> entries, {
  InboxFilter filter = InboxFilter.all,
  String query = '',
}) {
  final words = query.trim().toLowerCase();
  final shown = [
    for (final e in entries)
      if (e.passes(filter) && e.title.toLowerCase().contains(words)) e,
  ];
  final place = {for (final (i, e) in shown.indexed) e.thread: i};
  return shown..sort((a, b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    final newest = (b.latest?.sentAt ?? -1).compareTo(a.latest?.sentAt ?? -1);
    return newest != 0 ? newest : place[a.thread]! - place[b.thread]!;
  });
}

String _pinPrefix(String radioKey) => 'pin:$radioKey:';

/// The threads pinned to the top of a radio's chats.
final pinnedThreadsProvider = StreamProvider.family<Set<String>, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_pinPrefix(radioKey))
      .map((pins) => pins.keys.toSet()),
);

Future<void> setPinned(
  MeshStore store,
  String radioKey,
  String thread,
  bool pinned,
) {
  final key = '${_pinPrefix(radioKey)}$thread';
  return pinned ? store.saveSetting(key, '1') : store.removeSetting(key);
}
