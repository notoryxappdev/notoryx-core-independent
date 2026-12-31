import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/blocking.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'pin_pad.dart';

/// Everyone blocked, with a way to unblock them.
class BlockedScreen extends ConsumerWidget {
  const BlockedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // This screen would give the cover away, so it asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final blocked = ref.watch(blockListProvider).value ?? const BlockList();
    final radioKey = ref.watch(radioKeyProvider);
    final contacts = radioKey == null
        ? const <Contact>[]
        : ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[];
    String nameOf(String key) =>
        contacts.where((c) => c.publicKey == key).firstOrNull?.name ??
        context.l10n.unknownThread(key.substring(0, 8));
    final blocking = ref.read(blockingProvider);
    final names = blocked.names.toList()..sort();
    final keys = blocked.keys.toList()..sort();

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.blockedSenders)),
      body: blocked.isEmpty
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  context.l10n.nobodyIsBlockedToBlockSomeone,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(context.l10n.theirMessagesAreKeptButHidden),
                ),
                if (names.isNotEmpty)
                  ListTile(title: Text(context.l10n.onChannelsByName)),
                for (final name in names)
                  ListTile(
                    leading: const Icon(Icons.tag),
                    title: Text(name),
                    trailing: TextButton(
                      onPressed: () => blocking.unblockName(name),
                      child: Text(
                        context.l10n.unblock,
                        semanticsLabel: context.l10n.unblockName(name),
                      ),
                    ),
                  ),
                if (keys.isNotEmpty)
                  ListTile(title: Text(context.l10n.directMessages)),
                for (final key in keys)
                  ListTile(
                    leading: const Icon(Icons.person_off_outlined),
                    title: Text(nameOf(key)),
                    trailing: TextButton(
                      onPressed: () => blocking.unblockKey(key),
                      child: Text(
                        context.l10n.unblock,
                        semanticsLabel: context.l10n.unblockName(nameOf(key)),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
