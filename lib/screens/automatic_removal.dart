import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/node_cleanup.dart';
import '../app/safety.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../widgets/choice_tile.dart';
import 'manage_actions.dart';
import 'node_details.dart';

/// Has the app take contacts off the radio by itself once they haven't been
/// heard for a while, and shows who went.
class AutomaticRemoval extends ConsumerWidget {
  const AutomaticRemoval({super.key, required this.radioKey});

  final String radioKey;

  Future<void> _choose(BuildContext context, WidgetRef ref, int days) async {
    if (days == 0) return stopCleanup(ref.read(storeProvider), radioKey);
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    final cleaner = ref.read(nodeCleanerProvider);
    if (cleaner == null || cleaner.radioKey != radioKey) {
      return say(l10n.connectToTheRadioFirst);
    }
    say(l10n.readingBusy);
    try {
      await cleaner.refresh();
    } on RadioRequestException {
      messenger.hideCurrentSnackBar();
      return say(l10n.theRadioDidnTAnswer);
    }
    messenger.hideCurrentSnackBar();
    final quiet = await cleaner.quietFor(days);
    if (!context.mounted) return;
    final now = ref.read(safetyClockProvider)();
    final sure = await showDialog<bool>(
      context: context,
      builder: (_) => _AskFirst(days: days, quiet: quiet, now: now),
    );
    if (sure != true) return;
    try {
      await cleaner.start(days, [for (final q in quiet) q.contact.publicKey]);
    } on RadioRequestException {
      say(l10n.cleanupStopped);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final now = ref.watch(safetyClockProvider)();
    final state =
        ref.watch(cleanupStateProvider(radioKey)).value ?? const CleanupState();
    final onRadio = {
      for (final c
          in ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
        c.publicKey,
    };
    final gone = [
      for (final r in state.removed)
        if (!onRadio.contains(r.node.publicKey)) r,
    ];
    final connection = ref.watch(connectionProvider);
    final waits = state.waitsUntil;
    String ago(DateTime at) =>
        timeAgo(at.millisecondsSinceEpoch ~/ 1000, now, l10n);
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Text(text, style: theme.textTheme.bodySmall),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChoiceTile<int>(
          title: l10n.cleanupTitle,
          detail: l10n.cleanupDetail,
          value: state.days,
          choices: {
            for (final days in cleanupChoices)
              days: days == 0 ? l10n.off : l10n.cleanupAfter(days),
          },
          onChanged: (days) => _choose(context, ref, days),
        ),
        if (state.checked case final checked? when state.days > 0)
          note(l10n.cleanupChecked(ago(checked))),
        if (waits != null && waits.isAfter(now))
          note(
            l10n.cleanupWaiting(
              MaterialLocalizations.of(context).formatMediumDate(waits),
            ),
          ),
        if (gone.isNotEmpty)
          ExpansionTile(
            title: Text(l10n.cleanupRemoved),
            subtitle: Text(l10n.groupCount(gone.length)),
            children: [
              if (connection case Connected(:final radio))
                note(
                  radio.self.manualAddContacts
                      ? l10n.cleanupStaysAway
                      : l10n.cleanupComesBack,
                ),
              for (final (:node, :at) in gone)
                ListTile(
                  title: Text(node.name),
                  subtitle: Text(
                    '${nodeKind(NodeType.fromByte(node.type), l10n)} · ${ago(at)}',
                  ),
                  trailing: IconButton(
                    tooltip: l10n.addName(node.name),
                    icon: const Icon(Icons.person_add_alt),
                    onPressed: () => addDiscovered(context, ref, node),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Shows exactly who would be removed now, before anything happens.
class _AskFirst extends StatelessWidget {
  const _AskFirst({required this.days, required this.quiet, required this.now});

  final int days;
  final List<QuietContact> quiet;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.cleanupQuestion(days)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.cleanupNow(quiet.length)),
          for (final (:contact, :last) in quiet)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(nodeIcon(NodeType.fromByte(contact.type))),
              title: Text(contact.name),
              subtitle: Text(l10n.cleanupQuietFor(now.difference(last).inDays)),
            ),
          const SizedBox(height: 12),
          Text(l10n.cleanupLater),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.sntTurnOn),
        ),
      ],
    );
  }
}
