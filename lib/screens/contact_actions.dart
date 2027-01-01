/// What can be done with all of the radio's contacts at once.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/node_routes.dart';
import '../l10n/l10n.dart';

/// Reads every contact from the connected radio again, and says how many
/// there are.
Future<void> readContactsAgain(BuildContext context, WidgetRef ref) async {
  final state = ref.read(connectionProvider);
  if (state is! Connected) return;
  final store = ref.read(storeProvider);
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  String said;
  try {
    await state.sync.readAllContacts();
    final contacts = await store.contacts(state.radio.key);
    said = l10n.msndContactsRead(contacts.length);
  } on Object {
    said = l10n.msndContactsNotRead;
  }
  messenger.showSnackBar(SnackBar(content: Text(said)));
}

/// Asks first, then has the radio forget the routes of all its contacts.
Future<void> forgetAllRoutes(BuildContext context, WidgetRef ref) async {
  final state = ref.read(connectionProvider);
  if (state is! Connected) return;
  final store = ref.read(storeProvider);
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final contacts = {
    for (final c in await store.contacts(state.radio.key)) c.publicKey,
  };
  final chosen = decodeNodeRoutes(
    await store.setting('$nodeRoutePrefix${state.radio.key}'),
  );
  final kept = chosen.entries
      .where((e) => e.value.mode == RouteMode.keep && contacts.contains(e.key))
      .length;
  if (!context.mounted) return;
  final keptToo = await showDialog<bool>(
    context: context,
    builder: (_) => _ForgetRoutesDialog(kept: kept),
  );
  if (keptToo == null) return;
  var done = 0;
  String said;
  try {
    done = await state.sync.forgetAllRoutes(
      keptToo: keptToo,
      onDone: (count) => done = count,
    );
    said = l10n.msndRoutesForgotten(done);
  } on Object {
    said = l10n.msndRoutesStopped(done);
  }
  messenger.showSnackBar(SnackBar(content: Text(said)));
}

/// Gives null to leave all as it is, or whether the [kept] routes go too.
class _ForgetRoutesDialog extends StatefulWidget {
  const _ForgetRoutesDialog({required this.kept});

  final int kept;

  @override
  State<_ForgetRoutesDialog> createState() => _ForgetRoutesDialogState();
}

class _ForgetRoutesDialogState extends State<_ForgetRoutesDialog> {
  bool _keptToo = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.msndForgetRoutesTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.msndForgetRoutesBody),
          if (widget.kept > 0)
            CheckboxListTile(
              key: const ValueKey('forget-kept-too'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l10n.msndForgetKeptToo(widget.kept)),
              value: _keptToo,
              onChanged: (on) => setState(() => _keptToo = on ?? false),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _keptToo),
          child: Text(l10n.msndForget),
        ),
      ],
    );
  }
}
