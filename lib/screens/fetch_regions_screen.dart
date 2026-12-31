import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/channel_regions.dart';
import '../app/connection.dart';
import '../app/region_fetch.dart';
import '../l10n/l10n.dart';

/// Fetches regions from the repeaters in direct range and offers each one
/// for the person's own list, with the repeaters that reported it.
class FetchRegionsScreen extends ConsumerWidget {
  const FetchRegionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(regionFetchProvider);
    final canRun = ref.watch(regionPingProvider) != null;
    final mine = (ref.watch(myRegionsProvider).value ?? const <String>[])
        .toSet();
    final merged = state.merged;
    final busy =
        state.phase == RegionFetchPhase.listening ||
        state.phase == RegionFetchPhase.asking;
    final done = state.phase == RegionFetchPhase.done;
    final toAdd = [
      for (final r in merged.regions)
        if (!mine.contains(r.name)) r.name,
    ];
    final silent = state.silent;
    final head = <Widget>[
      Text(l10n.rgnFetchIntro),
      const SizedBox(height: 12),
      if (!canRun) Text(l10n.connectToTheRadioFirst),
      FilledButton.icon(
        key: const ValueKey('fetch-regions-start'),
        icon: const Icon(Icons.travel_explore),
        label: Text(l10n.rgnFetchTitle),
        onPressed: canRun && !busy
            ? () => ref.read(regionFetchProvider.notifier).run()
            : null,
      ),
      const SizedBox(height: 12),
      if (busy) ...[
        const LinearProgressIndicator(),
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(
            state.asking == null
                ? l10n.rgnFetchListening(regionFetchListen.inSeconds)
                : l10n.rgnFetchAsking(
                    state.asking!,
                    state.answers.length + 1,
                    state.repeaters.length,
                  ),
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (state.phase == RegionFetchPhase.failed)
        Text(l10n.theRadioCouldNotSendIt),
      if (done && state.repeaters.isEmpty)
        Text(
          state.heard == 0
              ? l10n.rgnFetchNobodyHeard
              : l10n.rgnFetchNoContacts(state.heard),
          key: const ValueKey('fetch-regions-none'),
        ),
      if (done && state.repeaters.isNotEmpty && !state.anyAnswered)
        Text(
          l10n.rgnFetchNoAnswers,
          key: const ValueKey('fetch-regions-no-answers'),
        ),
      if (done && state.anyAnswered && merged.regions.isEmpty)
        Text(l10n.rgnFetchNoRegions),
      if (merged.regions.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: const ValueKey('fetch-regions-add-all'),
            icon: const Icon(Icons.playlist_add),
            label: Text(l10n.rgnFetchAddAll),
            onPressed: toAdd.isEmpty
                ? null
                : () => addMyRegions(ref.read(storeProvider), toAdd),
          ),
        ),
    ];
    final tail = <Widget>[
      if (merged.skipped > 0) Text(l10n.rgnFetchSkipped(merged.skipped)),
      if (silent.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(
          l10n.rgnFetchSilentTitle,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final name in silent) Text(name),
      ],
    ];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.rgnFetchTitle)),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: merged.regions.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: head,
            );
          }
          if (i == merged.regions.length + 1) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: tail,
            );
          }
          final region = merged.regions[i - 1];
          final have = mine.contains(region.name);
          return ListTile(
            key: ValueKey('fetched-region-${region.name}'),
            contentPadding: EdgeInsets.zero,
            title: Text(region.name),
            subtitle: Text(l10n.rgnFetchFrom(region.from.join(', '))),
            trailing: have
                ? TextButton(
                    onPressed: null,
                    child: Text(l10n.rgnFetchAdded),
                  )
                : TextButton(
                    key: ValueKey('fetched-region-add-${region.name}'),
                    onPressed: () =>
                        addMyRegion(ref.read(storeProvider), region.name),
                    child: Text(l10n.add),
                  ),
          );
        },
      ),
    );
  }
}
