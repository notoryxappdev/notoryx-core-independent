/// The chat that is open beside the list of chats on a wide window.
///
/// There is never more than one: opening another takes its place, and a chat
/// that opens as a page of its own closes it.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'cover_mode.dart';
import 'inbox.dart';
import 'radios.dart';

/// From this width on, in logical pixels, the list and the open chat are
/// side by side.
const sideBySideFrom = 900.0;

/// Whether the window at [context] has room for a chat beside the list.
bool chatsSideBySide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= sideBySideFrom;

/// A chat to show beside the list.
final class SideChat {
  const SideChat({
    required this.radioKey,
    required this.thread,
    required this.title,
    required this.isChannel,
    this.id,
  });

  final String radioKey;
  final String thread;
  final String title;
  final bool isChannel;

  /// Its [InboxEntry.id] when it was opened. A slot can hold another channel
  /// later, and that one isn't this chat.
  final String? id;
}

final sideChatProvider = NotifierProvider<SideChats, SideChat?>(SideChats.new);

class SideChats extends Notifier<SideChat?> {
  @override
  SideChat? build() {
    // The cover and another radio both start with no chat open.
    ref.watch(coverModeProvider);
    ref.watch(radioSwitchesProvider);
    return null;
  }

  void open(SideChat chat) {
    if (!ref.read(coverModeProvider)) state = chat;
  }

  void close() => state = null;
}

/// What the chat [thread] is kept by on the radio [radioKey] now.
Future<String?> chatIdNow(
  MeshStore store,
  String radioKey,
  String thread,
) async {
  if (!thread.startsWith('c:')) return chatId(thread, null);
  final channel = (await store.channels(radioKey))
      .where((c) => Threads.channel(c.slot) == thread)
      .firstOrNull;
  return channel == null ? null : chatId(thread, channel);
}
