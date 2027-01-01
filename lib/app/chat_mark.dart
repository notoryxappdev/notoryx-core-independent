/// A name for a chat that stays the same on every radio and in every slot,
/// for what the person chose for it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'busy_channels.dart' show RadioChat;
import 'connection.dart';
import 'internet_posts.dart' show channelMark;

/// The mark of the chat in [channel].
String channelChatMark(Channel channel) => 'c:${channelMark(channel.secret)}';

String? _markOf(String thread, List<Channel> channels) {
  if (!thread.startsWith('c:')) return thread;
  final secret = channels
      .where((c) => Threads.channel(c.slot) == thread)
      .firstOrNull
      ?.secret;
  return secret == null ? null : 'c:${channelMark(secret)}';
}

/// The mark of [thread] on the radio [radioKey]: a channel by its key, never
/// by its slot. Null for a channel that isn't there.
Future<String?> chatMark(
  MeshStore store,
  String radioKey,
  String thread,
) async => _markOf(
  thread,
  thread.startsWith('c:') ? await store.channels(radioKey) : const [],
);

final chatMarkProvider = Provider.family<String?, RadioChat>(
  (ref, chat) => _markOf(
    chat.thread,
    chat.thread.startsWith('c:')
        ? ref.watch(channelsProvider(chat.radioKey)).value ?? const []
        : const [],
  ),
);
