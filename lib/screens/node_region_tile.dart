import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/node_choices.dart';
import '../app/node_region.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'channel_region_picker.dart';
import 'node_details.dart';

/// Whether the connected radio can send in a region. It counts as able to
/// until it says no.
final radioKnowsRegionsProvider = FutureProvider.autoDispose<bool>((ref) async {
  final sync = ref.watch(
    connectionProvider.select((c) => c is Connected ? c.sync : null),
  );
  return await sync?.knowsRegions() ?? true;
});

/// Shows and picks the region that requests to one repeater or room go out
/// in. Not there when the radio can't send in a region.
class NodeRegionTile extends ConsumerWidget {
  const NodeRegionTile({required this.radioKey, required this.node, super.key});

  final String radioKey;
  final NodeSummary node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(radioKnowsRegionsProvider).value == false) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final key = node.publicKey.toLowerCase();
    final region = ref.watch(nodeRegionsProvider(radioKey)).value?[key];
    final hint = [
      l10n.grepRegionDetail,
      if (node.type == NodeType.room) l10n.grepRegionRoom,
    ].join(' ');
    return ListTile(
      key: const ValueKey('node-region'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(region == null ? Icons.place_outlined : Icons.place),
      title: Text(l10n.grepRegionTitle),
      subtitle: Text(region ?? l10n.grepRegionOwn),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => Consumer(
          builder: (context, ref, _) => RegionPickerSheet(
            title: l10n.grepRegionTitle,
            hint: hint,
            none: l10n.grepRegionOwn,
            current: ref.watch(nodeRegionsProvider(radioKey)).value?[key],
            onPick: (region) =>
                setNodeRegion(ref.read(storeProvider), radioKey, key, region),
          ),
        ),
      ),
    );
  }
}
