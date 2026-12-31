import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// Asks before the radio forgets its route to [name] and floods instead.
Future<bool> confirmFlood(BuildContext context, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.rankFloodTitle),
        content: Text(context.l10n.rankFloodBody(name)),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('flood-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.rankFloodConfirm),
          ),
        ],
      ),
    ) ??
    false;
