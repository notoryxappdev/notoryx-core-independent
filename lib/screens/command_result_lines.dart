import 'package:flutter/material.dart';

import '../app/repeater_region_list.dart';
import '../l10n/l10n.dart';

/// Commands sent to a repeater, each with a tick or a cross and what the
/// repeater said.
class CommandResultLines extends StatelessWidget {
  const CommandResultLines({required this.lines, super.key});

  final List<CommandLineResult> lines;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [for (final line in lines) _ResultLine(line: line)],
  );
}

class _ResultLine extends StatelessWidget {
  const _ResultLine({required this.line});

  final CommandLineResult line;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final outcome = line.outcome;
    final ok = outcome == CommandOutcome.ok;
    final said = switch (outcome) {
      null => l10n.rgnLineNotSentYet,
      CommandOutcome.ok || CommandOutcome.refused =>
        line.reply.isEmpty ? l10n.rgnLineEmptyReply : line.reply,
      CommandOutcome.noReply => l10n.rgnLineNoReply,
      CommandOutcome.notSent => l10n.theRadioCouldNotSendIt,
    };
    return Padding(
      key: ValueKey('command-line-${line.command}'),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            outcome == null
                ? Icons.remove
                : ok
                ? Icons.check_circle_outline
                : Icons.cancel_outlined,
            size: 20,
            color: outcome == null
                ? scheme.outline
                : ok
                ? scheme.primary
                : scheme.error,
            semanticLabel: outcome == null
                ? l10n.rgnLineNotSentYet
                : ok
                ? l10n.rgnLineWorked
                : l10n.rgnLineFailed,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.command),
                Text(said, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
