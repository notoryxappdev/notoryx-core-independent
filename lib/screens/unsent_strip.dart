import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/outbox.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/core_widgets.dart';

/// Says how many messages still wait for the radio, and how many were held
/// back for you to decide about. Shows nothing when there are none.
class UnsentStrip extends ConsumerWidget {
  const UnsentStrip({super.key, required this.radioKey, required this.onOpen});

  final String radioKey;

  /// Opens a chat, by its thread. Given the oldest message's.
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Those that only wait for their turn say so in their chat.
    final queued = ref.watch(queuedProvider).value ?? const <int>{};
    final waiting = ref
        .watch(waitingMessagesProvider(radioKey))
        .value
        ?.where((m) => !queued.contains(m.id))
        .toList();
    final held = ref.watch(heldMessagesProvider(radioKey)).value;
    Widget row(List<Message> messages, IconData icon, String title) =>
        ActionRow(
          icon: icon,
          title: title,
          onTap: () => onOpen(messages.first.thread),
        );
    return Column(
      children: [
        if (held != null && held.isNotEmpty)
          row(held, Icons.pause_circle_outline, l10n.heldCount(held.length)),
        if (waiting != null && waiting.isNotEmpty)
          row(
            waiting,
            Icons.hourglass_empty,
            l10n.waitingCount(waiting.length),
          ),
      ],
    );
  }
}
