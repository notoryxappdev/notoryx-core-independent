import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/delivery.dart';
import '../app/node_journal.dart';
import '../app/node_routes.dart';
import '../app/outbox.dart' show waitsForSlot;
import '../app/safety.dart';
import '../app/stale_nodes.dart';
import '../app/troubleshooting.dart' show Trouble;
import '../app/who_heard.dart' show whoHeardId;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import 'flood_confirm.dart';
import 'manage_actions.dart' show sendAdvertAcrossMesh;
import 'passed_on_view.dart';
import 'path_map_screen.dart' show MessagePathScreen;
import 'route_screen.dart';
import 'troubleshooting_screen.dart';
import 'who_heard_sheet.dart';

enum _Choice {
  send,
  advertise,
  route,
  resetRoute,
  automatic,
  troubleshoot,
  paths,
  askWhoHeard,
}

/// Shows how far [message] got and, if it didn't get through, what to try.
/// [onSend] sends it once more.
Future<void> showDeliveryHelp(
  BuildContext context,
  WidgetRef ref,
  Message message, {
  required bool retrying,
  bool queued = false,
  required VoidCallback onSend,
  Contact? contact,
}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final mostTries = switch (ref.read(connectionProvider)) {
    Connected(:final sync) => sync.mostTries(message.id),
    _ => null,
  };
  final now = ref.read(safetyClockProvider)();
  final wrote = await ref
      .read(storeProvider)
      .lastIncomingAt(message.radioKey, message.thread);
  final heard = contact == null
      ? null
      : await journalLastHeard(
          ref.read(databaseProvider),
          message.radioKey,
          contact.publicKey,
        );
  final kept =
      contact != null &&
      (await nodeRoute(
            ref.read(storeProvider),
            message.radioKey,
            contact.publicKey,
          )).mode ==
          RouteMode.keep;
  if (!context.mounted) return;
  final packetId = await whoHeardId(ref, message);
  if (!context.mounted) return;
  final tips = deliveryTips(
    message,
    l10n: l10n,
    wroteBack: wrote != null,
    now: now,
    contact: contact,
    keptRoute: kept,
    lastHeard: [
      ?wrote,
      ?heard,
      ?plausibleHeard(advertTime(contact?.lastAdvert ?? 0), now),
    ].fold(null, (a, b) => a == null || b.isAfter(a) ? b : a),
  );
  final choice = await showDialog<_Choice>(
    context: context,
    builder: (_) => _DeliveryDialog(
      message: message,
      report: deliveryReport(
        message,
        l10n: l10n,
        retrying: retrying,
        queued: queued,
        unreadSlot: waitsForSlot(
          ref.read(unreadSlotsProvider).value ?? const {},
          message.thread,
          message.body,
        ),
        contact: contact,
        mostTries: mostTries,
      ),
      tips: tips,
      contact: contact,
      connected: ref.read(connectionProvider) is Connected,
      canAsk: packetId != null,
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == _Choice.send) return onSend();
  if (choice == _Choice.troubleshoot) {
    return openTrouble(context, Trouble.notDelivered);
  }
  if (choice == _Choice.askWhoHeard) return showWhoHeard(context, packetId!);
  if (choice == _Choice.paths) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            MessagePathScreen(message: message, sender: l10n.youLabel),
      ),
    );
    return;
  }
  if (choice == _Choice.route) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RouteScreen(contact: contact!, message: message),
      ),
    );
    return;
  }
  if (choice == _Choice.automatic) {
    await setNodeRoute(
      ref.read(storeProvider),
      message.radioKey,
      contact!.publicKey,
      const NodeRoute.automatic(),
    );
    messenger.showSnackBar(SnackBar(content: Text(l10n.grepNowAutomatic)));
    return;
  }
  if (choice == _Choice.advertise) return sendAdvertAcrossMesh(context, ref);
  if (!await confirmFlood(context, contact!.name)) return;
  final state = ref.read(connectionProvider);
  if (state is! Connected) return;
  String said;
  try {
    await state.sync.resetRoute(
      PublicKey.fromHex(contact.publicKey),
      letGo: true,
    );
    said = l10n.routeResetTheNextMessageFloods;
  } on RadioRequestException {
    said = l10n.theRadioCouldNotResetThe;
  }
  messenger.showSnackBar(SnackBar(content: Text(said)));
}

class _DeliveryDialog extends StatelessWidget {
  const _DeliveryDialog({
    required this.message,
    required this.report,
    required this.tips,
    required this.contact,
    required this.connected,
    required this.canAsk,
  });

  final Message message;
  final DeliveryReport report;
  final List<DeliveryTip> tips;
  final Contact? contact;
  final bool connected;

  /// Whether a server can be asked who heard it.
  final bool canAsk;

  static _Choice _choice(DeliveryAction action) => switch (action) {
    DeliveryAction.sendAgain => _Choice.send,
    DeliveryAction.advertise => _Choice.advertise,
    DeliveryAction.chooseRoute => _Choice.route,
    DeliveryAction.automaticRoute => _Choice.automatic,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = Theme.of(context).textTheme;
    final sent = DateTime.fromMillisecondsSinceEpoch(message.sentAt * 1000);
    final picksRoute = tips.any((t) => t.action == DeliveryAction.chooseRoute);
    Widget button(_Choice choice, String label) => TextButton(
      onPressed: () => Navigator.pop(context, choice),
      child: Text(label),
    );
    return AlertDialog(
      title: Text(report.headline),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!neverSent(message))
              Text(
                l10n.sent(
                  MaterialLocalizations.of(context).formatShortDate(sent),
                  TimeOfDay.fromDateTime(sent).format(context),
                ),
                style: text.bodySmall,
              ),
            for (final line in report.details)
              Padding(
                padding: const EdgeInsets.only(top: Gap.sm),
                child: Text(line),
              ),
            PassedOnSection(
              message: message,
              onPaths: () => Navigator.pop(context, _Choice.paths),
              onAsk: canAsk
                  ? () => Navigator.pop(context, _Choice.askWhoHeard)
                  : null,
            ),
            if (tips.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Gap.lg),
                child: Semantics(
                  header: true,
                  child: Text(l10n.deliveryWhatToTry, style: text.titleSmall),
                ),
              ),
            for (final tip in tips) ...[
              Padding(
                padding: const EdgeInsets.only(top: Gap.md),
                child: Text(tip.text),
              ),
              if (tip.action case final action? when connected)
                OutlinedButton(
                  onPressed: () => Navigator.pop(context, _choice(action)),
                  child: Text(switch (action) {
                    DeliveryAction.sendAgain => l10n.sendAgain,
                    DeliveryAction.advertise => l10n.deliverySendAdvert,
                    DeliveryAction.chooseRoute => l10n.deliveryPickRoute,
                    DeliveryAction.automaticRoute => l10n.grepUseAutomatic,
                  }),
                ),
            ],
          ],
        ),
      ),
      actions: [
        if (message.status == MessageStatus.failed)
          button(_Choice.troubleshoot, l10n.trblTitle),
        if (message.status == MessageStatus.held)
          button(_Choice.send, l10n.sendNow),
        if (contact != null && !(picksRoute && connected))
          button(_Choice.route, l10n.routeButton),
        if (connected &&
            contact != null &&
            contact!.outPathLength != pathUnknown)
          button(_Choice.resetRoute, l10n.resetRoute),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.close),
        ),
      ],
    );
  }
}
