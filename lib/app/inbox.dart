/// The order and filters of the Chats list, and the chats pinned to its top.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'internet_posts.dart' show channelMark;
import 'text_folding.dart';

/// Which chats the list shows.
enum InboxFilter { all, unread, direct, channels }

/// What the list goes by. Pinned chats are on top in every order.
enum ChatSort {
  newest,

  /// Chats that ask for attention, then the rest, each newest first.
  unread,
  name,

  /// As the person put them.
  own,
}

/// What the pin and the place of the chat [thread] are kept by: for a
/// [channel] its key, not its slot, which can hold another channel later.
String chatId(String thread, Channel? channel) =>
    channel == null ? thread : 'k:${channelMark(channel.secret)}';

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

  String get id => chatId(thread, channel);

  /// Whether it asks for attention: a quieter chat never does.
  bool get wantsReading => unread > 0 && alerts == ChatAlerts.all;

  bool passes(InboxFilter filter) => switch (filter) {
    InboxFilter.all => true,
    InboxFilter.unread => wantsReading,
    InboxFilter.direct => !isChannel,
    InboxFilter.channels => isChannel,
  };
}

/// A chat's name as it's compared: without capitals, accents and a leading
/// `#`.
String _plainName(String name) {
  final plain = foldText(name);
  return plain.startsWith('#') ? plain.substring(1).trimLeft() : plain;
}

/// Whether [query] says anything to look for in a name, and [name] holds it.
bool nameMatches(String name, String query) {
  final words = _plainName(query);
  return words.isNotEmpty && _plainName(name).contains(words);
}

/// [entries] that pass [filter] and whose title holds [query], pinned ones
/// first, and then by [sort]. Where that says nothing the newest is first,
/// and chats with no messages yet come last, in the order given. [own] has
/// the ids in the person's own order; a chat that isn't in it is on top.
List<InboxEntry> arrangeInbox(
  Iterable<InboxEntry> entries, {
  InboxFilter filter = InboxFilter.all,
  String query = '',
  ChatSort sort = ChatSort.newest,
  List<String> own = const [],
}) {
  final all = _plainName(query).isEmpty;
  final shown = [
    for (final e in entries)
      if (e.passes(filter) && (all || nameMatches(e.title, query))) e,
  ];
  final place = {for (final (i, e) in shown.indexed) e.thread: i};
  final names = {
    if (sort == ChatSort.name)
      for (final e in shown) e.thread: _plainName(e.title),
  };
  final ownPlace = {for (final (i, id) in own.indexed) id: i};
  final ids = {
    if (sort == ChatSort.own)
      for (final e in shown) e.thread: ownPlace[e.id] ?? -1,
  };
  int unread(InboxEntry e) => e.wantsReading ? 0 : 1;
  return shown..sort((a, b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    final sorted = switch (sort) {
      ChatSort.newest => 0,
      ChatSort.unread => unread(a) - unread(b),
      ChatSort.name => names[a.thread]!.compareTo(names[b.thread]!),
      ChatSort.own => ids[a.thread]! - ids[b.thread]!,
    };
    if (sorted != 0) return sorted;
    final newest = (b.latest?.sentAt ?? -1).compareTo(a.latest?.sentAt ?? -1);
    return newest != 0 ? newest : place[a.thread]! - place[b.thread]!;
  });
}

String _pinPrefix(String radioKey) => 'pin:$radioKey:';

/// The chats pinned to the top of a radio's list, by [InboxEntry.id].
final pinnedChatsProvider = StreamProvider.family<Set<String>, String>((
  ref,
  radioKey,
) async* {
  final store = ref.watch(storeProvider);
  // Old pins wait for the radio's channels.
  ref.watch(
    channelsProvider(radioKey).select((c) => c.value?.isNotEmpty ?? false),
  );
  await movePins(store, radioKey);
  yield* store
      .watchSettingsWithPrefix(_pinPrefix(radioKey))
      .map((pins) => pins.keys.toSet());
});

/// Gives pins kept by slot, as they once were, to the channel in that slot.
/// Those of empty slots go, or a later channel there would get them. While
/// no channels are stored nobody can tell, so all of them stay.
Future<void> movePins(MeshStore store, String radioKey) =>
    store.inOneStep(() async {
      final prefix = _pinPrefix(radioKey);
      final pins = await store.watchSettingsWithPrefix(prefix).first;
      final old = pins.keys.where((id) => id.startsWith('c:')).toSet();
      if (old.isEmpty) return;
      final channels = await store.channels(radioKey);
      if (channels.isEmpty) return;
      for (final c in channels) {
        final thread = Threads.channel(c.slot);
        if (old.contains(thread)) {
          await store.saveSetting('$prefix${chatId(thread, c)}', '1');
        }
      }
      for (final thread in old) {
        await store.removeSetting('$prefix$thread');
      }
    });

/// Pins the chat with the [InboxEntry.id] [id], or takes its pin off.
Future<void> setPinned(
  MeshStore store,
  String radioKey,
  String id,
  bool pinned,
) {
  final key = '${_pinPrefix(radioKey)}$id';
  return pinned ? store.saveSetting(key, '1') : store.removeSetting(key);
}
