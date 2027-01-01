import 'package:flutter/material.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';

/// How far a message you wrote has got.
class MessageStatusIcon extends StatelessWidget {
  const MessageStatusIcon(this.status, {this.queued = false, super.key});

  final MessageStatus status;

  /// Whether it waits for the messages before it.
  final bool queued;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, label) = switch (status) {
      _ when queued => (Icons.hourglass_empty, l10n.msndWaitsTurn),
      MessageStatus.pending => (Icons.schedule, l10n.sendingStatus),
      MessageStatus.sent => (Icons.check, l10n.sentStatus),
      MessageStatus.delivered => (Icons.done_all, l10n.deliveredStatus),
      MessageStatus.failed => (Icons.error_outline, l10n.notSent),
      MessageStatus.received => (Icons.check, l10n.receivedStatus),
      MessageStatus.waiting => (Icons.hourglass_empty, l10n.waitingStatus),
      MessageStatus.held => (Icons.pause_circle_outline, l10n.deliveryHeld),
    };
    return Icon(
      icon,
      size: 14,
      semanticLabel: label,
      color: status == MessageStatus.failed
          ? Theme.of(context).colorScheme.error
          : null,
    );
  }
}
