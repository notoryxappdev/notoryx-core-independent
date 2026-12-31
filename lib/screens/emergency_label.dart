import 'package:flutter/material.dart';

import '../app/emergency_words.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/emergency_text.dart';

/// Under an emergency message: that it is one and how serious, in words, or
/// that it is only a drill, and that nobody checked who sent it. Its own
/// text stays above. Takes no room under any other message.
class EmergencyLabel extends StatelessWidget {
  const EmergencyLabel(this.body, {this.mine = false, super.key});

  /// The message's text.
  final String body;

  /// Whether this person sent it, who knows that they did.
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final emergency = EmergencyText.parse(body);
    final words = emergencyWords(context.l10n, body);
    if (emergency == null || words == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgent = emergency.callsForHelp;
    final ink = urgent ? scheme.onErrorContainer : scheme.onSurface;
    return Container(
      key: const ValueKey('emergency-label'),
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: urgent ? scheme.errorContainer : scheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: urgent ? scheme.error : scheme.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(
              urgent ? Icons.warning_amber : Icons.info_outline,
              size: 18,
              color: ink,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  words,
                  style: theme.textTheme.labelLarge?.copyWith(color: ink),
                ),
                if (!mine)
                  Text(
                    context.l10n.cmsgNotProven,
                    style: theme.textTheme.labelSmall?.copyWith(color: ink),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
