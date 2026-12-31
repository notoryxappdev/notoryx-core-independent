/// Whether a chat opens at the first new message or at the newest one.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import 'connection.dart';

const openAtNewSetting = 'chats_open_at_new';

/// To look for the first new message, a chat loads no more than this many.
const openAtNewReach = 500;

Future<bool> opensAtNew(MeshStore store) async =>
    await store.setting(openAtNewSetting) == 'on';

/// Off until the person turns it on.
final openAtNewProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(openAtNewSetting)
      .map((s) => s[''] == 'on')
      .distinct(),
);

/// The setting's row in Settings.
class OpenAtNewTile extends ConsumerWidget {
  const OpenAtNewTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SwitchListTile(
    key: const ValueKey('open-at-new'),
    secondary: const Icon(Icons.mark_chat_unread_outlined),
    title: Text(context.l10n.cviewOpenAtNew),
    subtitle: Text(context.l10n.cviewOpenAtNewDetail),
    value: ref.watch(openAtNewProvider).value ?? false,
    onChanged: (on) => ref
        .read(storeProvider)
        .saveSetting(openAtNewSetting, on ? 'on' : 'off'),
  );
}
