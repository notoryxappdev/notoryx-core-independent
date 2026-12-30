import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/busy_channels.dart';
import '../app/connection.dart';
import '../l10n/l10n.dart';

/// The switch for summing up a busy channel instead of alerting on every
/// post.
class BusyChannelTile extends ConsumerWidget {
  const BusyChannelTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SwitchListTile(
    key: const ValueKey('busy-channels'),
    secondary: const Icon(Icons.notifications_paused_outlined),
    title: Text(context.l10n.notifyBusy),
    subtitle: Text(context.l10n.notifyBusyDetail),
    isThreeLine: true,
    value: ref.watch(busyChannelsProvider).value ?? true,
    onChanged: (on) => setBusyChannels(ref.read(storeProvider), on: on),
  );
}
