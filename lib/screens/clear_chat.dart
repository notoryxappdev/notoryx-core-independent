import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/internet_posts.dart';
import '../app/missed_posts.dart' show noteChannelCleared;
import '../app/notifications.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';

/// Deletes everything in the chat [thread] from this phone, once the person
/// agrees. [channel] is the channel it is about, or null for a direct chat.
/// Says whether it was cleared.
Future<bool> clearChat(
  BuildContext context,
  WidgetRef ref, {
  required String radioKey,
  required String thread,
  Channel? channel,
}) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.clearChatTitle),
      content: Text(context.l10n.clearChatBody),
      scrollable: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.l10n.clearChat),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return false;
  // Kept, as the page can close while this works.
  final store = ref.read(storeProvider);
  final notifier = ref.read(messageNotifierProvider);
  final clock = ref.read(safetyClockProvider);
  if (ref.read(connectionProvider) case Connected(:final sync)) {
    // Those that wait first, or stopping one would let the next go out.
    for (final ids in [sync.queued, sync.retrying]) {
      for (final id in await store.messagesIn(radioKey, thread, ids)) {
        await sync.stopTrying(id);
      }
    }
  }
  // Their notifications go too, which needs the messages to still be there.
  await readChat(store, notifier, radioKey, thread);
  final clearedAt = clock();
  await store.clearThread(radioKey, thread);
  if (channel != null) {
    final mark = channelMark(channel.secret);
    await noteChannelCleared(store, radioKey, mark, clearedAt);
    await forgetInternetPosts(store, radioKey, which: (p) => p.channel == mark);
  }
  return true;
}
