import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'identity_key_screen.dart';

/// What someone chose when warned that a key is about to be lost.
enum KeyLossChoice { cancel, backUp, proceed }

/// Warns that an action erases or replaces a private key. Going ahead takes
/// a tick as well as the [proceed] button. With [backUp] set, a button by
/// that name offers to save the key first.
Future<KeyLossChoice> askKeyLoss(
  BuildContext context, {
  required String title,
  required String body,
  required String proceed,
  String? backUp,
}) async =>
    await showDialog<KeyLossChoice>(
      context: context,
      builder: (_) => _KeyLossDialog(
        title: title,
        body: body,
        proceed: proceed,
        backUp: backUp,
      ),
    ) ??
    KeyLossChoice.cancel;

/// [askKeyLoss] for the connected radio's own key. Backing up opens the
/// identity key screen, then asks again. True to go ahead.
Future<bool> confirmOwnKeyLoss(
  BuildContext context, {
  required String title,
  required String body,
  required String proceed,
}) async {
  while (true) {
    final choice = await askKeyLoss(
      context,
      title: title,
      body: body,
      proceed: proceed,
      backUp: context.l10n.keyLossBackUpFirst,
    );
    if (choice != KeyLossChoice.backUp) return choice == KeyLossChoice.proceed;
    if (!context.mounted) return false;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const IdentityKeyScreen()));
    if (!context.mounted) return false;
  }
}

/// [askKeyLoss] for a command that erases or replaces the key of another
/// node, [name]. Its key can't be read over the mesh, so there is no backup
/// to offer. True to go ahead.
Future<bool> confirmRemoteKeyLoss(BuildContext context, String name) async =>
    await askKeyLoss(
      context,
      title: context.l10n.cliDestructiveTitle,
      body: context.l10n.keyLossRemote(name),
      proceed: context.l10n.cliRunIt,
    ) ==
    KeyLossChoice.proceed;

class _KeyLossDialog extends StatefulWidget {
  const _KeyLossDialog({
    required this.title,
    required this.body,
    required this.proceed,
    required this.backUp,
  });

  final String title;
  final String body;
  final String proceed;
  final String? backUp;

  @override
  State<_KeyLossDialog> createState() => _KeyLossDialogState();
}

class _KeyLossDialogState extends State<_KeyLossDialog> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: scheme.error),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.body),
            const SizedBox(height: 16),
            if (widget.backUp case final label?)
              FilledButton.icon(
                key: const ValueKey('key-loss-back-up'),
                onPressed: () => Navigator.pop(context, KeyLossChoice.backUp),
                icon: const Icon(Icons.key),
                label: Text(label),
              ),
            CheckboxListTile(
              key: const ValueKey('key-loss-accept'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(context.l10n.keyLossAccept),
              value: _accepted,
              onChanged: (on) => setState(() => _accepted = on ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, KeyLossChoice.cancel),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          key: const ValueKey('key-loss-proceed'),
          style: TextButton.styleFrom(foregroundColor: scheme.error),
          onPressed: _accepted
              ? () => Navigator.pop(context, KeyLossChoice.proceed)
              : null,
          child: Text(widget.proceed),
        ),
      ],
    );
  }
}
