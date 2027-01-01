import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

/// What the menu in a chat's title bar offers, in the order listed. Each has
/// the key `chat-menu-` and its name.
enum ChatMenuChoice { details, route, region, elsewhere, schedule, text, clear }

/// The menu in a chat's title bar, in words. Only what has a label in
/// [labels] is listed; what is in [on] has a tick.
class ChatMenuButton extends StatelessWidget {
  const ChatMenuButton({
    required this.labels,
    required this.onSelected,
    this.on = const {},
    super.key,
  });

  final Map<ChatMenuChoice, String> labels;
  final Set<ChatMenuChoice> on;
  final ValueChanged<ChatMenuChoice> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<ChatMenuChoice>(
    key: const ValueKey('chat-menu'),
    tooltip: context.l10n.uichChatMenu,
    onSelected: onSelected,
    itemBuilder: (context) => [
      for (final choice in ChatMenuChoice.values)
        if (labels[choice] case final label?)
          PopupMenuItem(
            key: ValueKey('chat-menu-${choice.name}'),
            value: choice,
            child: _MenuRow(
              icon: switch (choice) {
                ChatMenuChoice.details => Icons.person_outline,
                ChatMenuChoice.route => Icons.alt_route,
                ChatMenuChoice.region => Icons.place_outlined,
                ChatMenuChoice.elsewhere => Icons.swap_horiz,
                ChatMenuChoice.schedule => Icons.schedule_send,
                ChatMenuChoice.text => Icons.compress,
                ChatMenuChoice.clear => Icons.delete_outline,
              },
              label: label,
              on: on.contains(choice),
              danger: choice == ChatMenuChoice.clear,
            ),
          ),
    ],
  );
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    required this.on,
    required this.danger,
  });

  final IconData icon;
  final String label;
  final bool on;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colour = danger ? CorePalette.of(context).alert : null;
    return Padding(
      // Long labels take more than one line.
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, color: colour),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: colour == null ? null : TextStyle(color: colour),
            ),
          ),
          if (on) const Icon(Icons.check, size: 20),
        ],
      ),
    );
  }
}
