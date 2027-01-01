/// The chat that is open beside the list of chats on a wide window.
///
/// There is never more than one: opening another takes its place, and a chat
/// that opens as a page of its own closes it.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'area_messages.dart' show keptLimitsProvider;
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

/// What was chosen in a chat for the next message, besides its text.
///
/// [inArea] limits it to the area around the radio. [id] is the
/// [InboxEntry.id] of the chat it was chosen in, when that is known.
typedef ChatChoices = ({
  bool inArea,
  ({Message message, String name})? replyTo,
  String? id,
});

final sideChatProvider = NotifierProvider<SideChats, SideChat?>(SideChats.new);

class SideChats extends Notifier<SideChat?> {
  /// What was chosen in the chats, by radio and thread, also in those that
  /// are a page of their own. What was typed is stored, so what goes with it
  /// mustn't be lost either when the chat is left or makes way for another
  /// tab, another chat or a narrow window.
  final _choices = <(String, String), ChatChoices>{};

  Future<void>? _busy;

  /// Done once nothing that [hold] was given is going on any more. Null when
  /// nothing is.
  Future<void>? get busy => _busy;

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

  /// Keeps what was chosen in [thread], for when that chat is shown again.
  /// [id] is its [InboxEntry.id], as a slot can hold another channel later.
  void keep(
    String radioKey,
    String thread, {
    required bool inArea,
    required ({Message message, String name})? replyTo,
    required String? id,
  }) {
    if (!ref.mounted || ref.read(coverModeProvider)) return;
    _choices[(radioKey, thread)] = (inArea: inArea, replyTo: replyTo, id: id);
    // For what posts there from elsewhere.
    ref
        .read(keptLimitsProvider.notifier)
        .set((radioKey: radioKey, thread: thread), limited: inArea, id: id);
  }

  /// What was chosen in [thread]. Nothing while the cover is up.
  ChatChoices? choicesIn(String radioKey, String thread) =>
      !ref.mounted || ref.read(coverModeProvider)
      ? null
      : _choices[(radioKey, thread)];

  void forgetChoices(String radioKey, String thread) {
    _choices.remove((radioKey, thread));
    if (!ref.mounted) return;
    ref.read(keptLimitsProvider.notifier).set((
      radioKey: radioKey,
      thread: thread,
    ), limited: false);
  }

  /// Keeps the open chat from being turned into a page until [work], which
  /// still needs it, is done.
  Future<T> hold<T>(Future<T> work) {
    late final Future<void> all;
    all =
        Future.wait<void>([
          ?_busy,
          work.then<void>((_) {}, onError: (Object _) {}),
        ]).whenComplete(() {
          if (identical(_busy, all)) _busy = null;
        });
    _busy = all;
    return work;
  }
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
