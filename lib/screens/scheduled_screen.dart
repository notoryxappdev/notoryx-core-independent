import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/safety.dart';
import '../app/scheduled_messages.dart';
import '../l10n/l10n.dart';
import '../widgets/core_widgets.dart';
import 'pin_pad.dart';

/// Offers when to send, and returns the time. Null if cancelled.
Future<DateTime?> pickSendTime(BuildContext context, DateTime now) async {
  final tomorrow = DateTime(now.year, now.month, now.day + 1, 8);
  final choice = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final (label, at) in [
            (context.l10n.inMinutes(15), now.add(const Duration(minutes: 15))),
            (context.l10n.inHours(1), now.add(const Duration(hours: 1))),
            (context.l10n.inHours(3), now.add(const Duration(hours: 3))),
            (context.l10n.tomorrowAt8, tomorrow),
          ])
            ListTile(
              title: Text(label),
              onTap: () => Navigator.pop(context, at),
            ),
          ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(context.l10n.pickATime),
            onTap: () => Navigator.pop(context, 'pick'),
          ),
        ],
      ),
    ),
  );
  if (choice is DateTime) return choice;
  if (choice != 'pick' || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(now),
  );
  if (time == null) return null;
  final today = DateTime(now.year, now.month, now.day, time.hour, time.minute);
  // A time already past today means tomorrow.
  return today.isAfter(now)
      ? today
      : DateTime(now.year, now.month, now.day + 1, time.hour, time.minute);
}

String _when(DateTime at) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${at.month}/${at.day} ${two(at.hour)}:${two(at.minute)}';
}

/// A link to the waiting messages, shown only when there are some.
class ScheduledStrip extends ConsumerWidget {
  const ScheduledStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(coverModeProvider)
        ? 0
        : ref.watch(scheduledMessagesProvider).value?.length ?? 0;
    if (count == 0) return const SizedBox.shrink();
    return ActionRow(
      icon: Icons.schedule_send,
      title: context.l10n.scheduledCount(count),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const ScheduledScreen())),
    );
  }
}

/// Lists the waiting messages, and cancels them.
class ScheduledScreen extends ConsumerWidget {
  const ScheduledScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // This screen would give the cover away, so it asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final list = ref.watch(scheduledMessagesProvider).value ?? const [];
    final now = ref.read(safetyClockProvider)();
    final connected = ref.watch(connectionProvider) is Connected;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.scheduledMessages)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              connected
                  ? context.l10n.scheduledConnectedNote
                  : context.l10n.scheduledWaitingNote,
            ),
          ),
          for (final m in list)
            ListTile(
              title: Text(m.title),
              subtitle: Text(
                '${m.isMissed(now) ? context.l10n.missedNotSent : _when(m.at)}\n${m.text}',
              ),
              isThreeLine: true,
              trailing: IconButton(
                tooltip: context.l10n.cancelThisMessage,
                icon: const Icon(Icons.delete_outline),
                onPressed: () =>
                    ref.read(scheduledMessagesProvider.notifier).remove(m.id),
              ),
            ),
        ],
      ),
    );
  }
}
