import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/channel_regions.dart';
import '../app/connection.dart';
import '../l10n/l10n.dart';
import 'my_regions_screen.dart';

/// A channel's name with the region its posts go out in underneath.
class ChannelRegionTitle extends ConsumerWidget {
  const ChannelRegionTitle({
    required this.title,
    required this.radioKey,
    required this.slot,
    super.key,
  });

  final String title;
  final String radioKey;
  final int slot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final region = ref
        .watch(channelRegionProvider((radioKey: radioKey, slot: slot)))
        .value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title),
        Text(
          region == null
              ? context.l10n.rgnWholeMesh
              : context.l10n.rgnSendsIn(region),
          key: const ValueKey('channel-region-label'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Opens the region picker of one channel.
class ChannelRegionButton extends ConsumerWidget {
  const ChannelRegionButton({
    required this.radioKey,
    required this.slot,
    super.key,
  });

  final String radioKey;
  final int slot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final region = ref
        .watch(channelRegionProvider((radioKey: radioKey, slot: slot)))
        .value;
    return IconButton(
      key: const ValueKey('channel-region'),
      tooltip: region == null
          ? '${context.l10n.rgnPickerTitle}: ${context.l10n.rgnWholeMesh}'
          : '${context.l10n.rgnPickerTitle}: $region',
      isSelected: region != null,
      icon: const Icon(Icons.place_outlined),
      selectedIcon: const Icon(Icons.place),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => _RegionSheet(radioKey: radioKey, slot: slot),
      ),
    );
  }
}

class _RegionSheet extends ConsumerWidget {
  const _RegionSheet({required this.radioKey, required this.slot});

  final String radioKey;
  final int slot;

  Future<void> _pick(BuildContext context, WidgetRef ref, String? region) async {
    final navigator = Navigator.of(context);
    await setChannelRegion(ref.read(storeProvider), radioKey, slot, region);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref
        .watch(channelRegionProvider((radioKey: radioKey, slot: slot)))
        .value;
    final mine = ref.watch(myRegionsProvider).value ?? const <String>[];
    // A region picked before it left the list can still be cleared here.
    final names = {...mine, ?current}.toList()..sort();
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                l10n.rgnPickerTitle,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(l10n.rgnPickerHint),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: names.length + 2,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return ListTile(
                      key: const ValueKey('region-whole-mesh'),
                      leading: const Icon(Icons.public),
                      title: Text(l10n.rgnWholeMesh),
                      selected: current == null,
                      trailing: current == null
                          ? Icon(Icons.check, semanticLabel: l10n.rgnChosen)
                          : null,
                      onTap: () => _pick(context, ref, null),
                    );
                  }
                  if (i == names.length + 1) {
                    return ListTile(
                      key: const ValueKey('region-manage'),
                      leading: const Icon(Icons.edit_location_alt_outlined),
                      title: Text(l10n.rgnMyRegions),
                      subtitle: names.isEmpty
                          ? Text(l10n.rgnNoRegionsYet)
                          : null,
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        final navigator = Navigator.of(context)..pop();
                        navigator.push(
                          MaterialPageRoute<void>(
                            builder: (_) => const MyRegionsScreen(),
                          ),
                        );
                      },
                    );
                  }
                  final name = names[i - 1];
                  final chosen = name == current;
                  return ListTile(
                    key: ValueKey('region-pick-$name'),
                    leading: const Icon(Icons.place_outlined),
                    title: Text(name),
                    subtitle: chosen ? Text(l10n.rgnTapToClear) : null,
                    selected: chosen,
                    trailing: chosen
                        ? Icon(Icons.check, semanticLabel: l10n.rgnChosen)
                        : null,
                    // Tapping the one in use clears it.
                    onTap: () => _pick(context, ref, chosen ? null : name),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
