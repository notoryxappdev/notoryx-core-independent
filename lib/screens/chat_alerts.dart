import 'package:flutter/material.dart';

import '../app/alert_choices.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';

IconData chatAlertsIcon(ChatAlerts alerts) => switch (alerts) {
  ChatAlerts.all => Icons.notifications_active_outlined,
  ChatAlerts.mentions => Icons.notifications_paused_outlined,
  ChatAlerts.none => Icons.notifications_off_outlined,
};

String chatAlertsLabel(AppLocalizations l10n, ChatAlerts alerts) =>
    switch (alerts) {
      ChatAlerts.all => l10n.chatAlertsAll,
      ChatAlerts.mentions => l10n.chatAlertsMentions,
      ChatAlerts.none => l10n.chatAlertsNone,
    };

/// Asks which messages in [thread] notify, and saves the answer.
Future<void> pickChatAlerts(
  BuildContext context,
  MeshStore store, {
  required String radioKey,
  required String thread,
}) async {
  final now = await store.alertsFor(radioKey, thread);
  final kind = thread.startsWith('c:')
      ? MessageKind.channel
      : MessageKind.direct;
  final off = !(await readAlertChoices(store)).lets(kind);
  if (!context.mounted) return;
  final picked = await pickChoice(
    context,
    title: context.l10n.chatAlertsTitle,
    value: now,
    note: !off
        ? null
        : kind == MessageKind.channel
        ? context.l10n.clangChannelsOff
        : context.l10n.clangDirectOff,
    choices: {
      for (final a in ChatAlerts.values) a: chatAlertsLabel(context.l10n, a),
    },
  );
  if (picked != null) await store.setAlerts(radioKey, thread, picked);
}
