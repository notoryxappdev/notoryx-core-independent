import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/repeater_logins.dart';
import '../l10n/l10n.dart';

/// The repeaters and room servers whose password is kept on this phone,
/// with a way to forget one or all of them. Passwords are never shown.
class SavedLoginsScreen extends ConsumerWidget {
  const SavedLoginsScreen({super.key});

  Future<void> _forgetAll(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.rloginForgetAllQ),
        content: Text(l10n.rloginForgetAllBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.rloginForgetAll),
          ),
        ],
      ),
    );
    if (yes ?? false) await ref.read(savedLoginsProvider.notifier).forgetAll();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final logins = ref.watch(savedLoginsProvider).value ?? const [];
    final radioKey = ref.watch(radioKeyProvider);
    final contacts = radioKey == null
        ? const <({String publicKey, String name})>[]
        : [
            for (final c
                in ref.watch(contactsProvider(radioKey)).value ?? const [])
              (publicKey: c.publicKey.toLowerCase(), name: c.name),
          ];
    String nameOf(String key) =>
        contacts.where((c) => c.publicKey == key).firstOrNull?.name ??
        l10n.rloginUnknownNode(key.substring(0, 12).toUpperCase());

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.rloginSavedTitle),
        actions: [
          if (logins.isNotEmpty)
            TextButton(
              onPressed: () => _forgetAll(context, ref),
              child: Text(l10n.rloginForgetAll),
            ),
        ],
      ),
      body: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: logins.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                logins.isEmpty ? l10n.rloginSavedEmpty : l10n.rloginSavedNote,
              ),
            );
          }
          final login = logins[i - 1];
          final name = nameOf(login.publicKey);
          return ListTile(
            key: ValueKey('rlogin-saved-${login.publicKey}'),
            leading: const Icon(Icons.key_outlined),
            title: Text(name),
            subtitle: Text(
              l10n.rloginSavedOn(login.savedAt.toString().substring(0, 10)),
            ),
            trailing: Semantics(
              label: l10n.rloginForgetNamed(name),
              excludeSemantics: true,
              button: true,
              child: TextButton(
                onPressed: () => ref
                    .read(savedLoginsProvider.notifier)
                    .forget(login.publicKey),
                child: Text(l10n.rloginForget),
              ),
            ),
          );
        },
      ),
    );
  }
}
