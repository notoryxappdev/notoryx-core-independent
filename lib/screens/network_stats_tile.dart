import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/network_stats_sharing.dart';
import '../l10n/l10n.dart';

/// The switch for opt-in network stats, with what is sent spelled out.
class NetworkStatsShareTile extends ConsumerWidget {
  const NetworkStatsShareTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SwitchListTile(
    key: const ValueKey('share-network-stats'),
    secondary: const Icon(Icons.insights),
    title: Text(context.l10n.networkStatsShare),
    subtitle: Text(context.l10n.networkStatsShareSubtitle),
    isThreeLine: true,
    value: ref.watch(networkStatsShareProvider).value ?? false,
    onChanged: (on) => setNetworkStatsShare(ref.read(storeProvider), on: on),
  );
}
