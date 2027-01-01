import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/channel_regions.dart';
import '../app/node_region.dart';
import '../app/connection.dart';
import '../l10n/l10n.dart';
import 'fetch_regions_screen.dart';

/// What to tell the person about a region name that can't be used.
String regionNameProblemText(AppLocalizations l10n, RegionNameProblem p) =>
    switch (p) {
      RegionNameProblem.empty => l10n.rgnNameEmpty,
      RegionNameProblem.tooLong => l10n.rgnNameTooLong(maxMyRegionNameLength),
      RegionNameProblem.badCharacters => l10n.rgnNameBadCharacters,
    };

/// The person's own list of regions: one list for every radio, in
/// alphabetical order. Regions are added by hand or fetched from repeaters
/// nearby.
class MyRegionsScreen extends ConsumerStatefulWidget {
  const MyRegionsScreen({super.key});

  @override
  ConsumerState<MyRegionsScreen> createState() => _MyRegionsScreenState();
}

class _MyRegionsScreenState extends ConsumerState<MyRegionsScreen> {
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final l10n = context.l10n;
    final problem = myRegionNameProblem(_name.text);
    if (problem != null) {
      setState(() => _error = regionNameProblemText(l10n, problem));
      return;
    }
    final result = await addMyRegion(ref.read(storeProvider), _name.text);
    if (!mounted) return;
    setState(() {
      _error = switch (result) {
        AddRegionResult.added => null,
        AddRegionResult.alreadyThere => l10n.rgnAlreadyInList,
        AddRegionResult.badName => l10n.rgnNameBadCharacters,
        AddRegionResult.listFull => l10n.rgnListFull(maxMyRegions),
      };
      if (result == AddRegionResult.added) _name.clear();
    });
  }

  Future<void> _delete(String name) async {
    final store = ref.read(storeProvider);
    final used = await channelsUsingRegion(store, name);
    final nodes = await nodesUsingRegion(store, name);
    if (!mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.rgnDeleteTitle(name)),
        content: Text(
          [
            used == 0
                ? context.l10n.rgnDeleteBody
                : context.l10n.rgnDeleteBodyUsed(used),
            if (nodes > 0) context.l10n.grepRegionDropped(nodes),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    if (sure == true) await removeMyRegion(store, name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final names = ref.watch(myRegionsProvider).value ?? const <String>[];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.rgnMyRegions)),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: names.length + 1,
        itemBuilder: (context, i) {
          if (i > 0) {
            final name = names[i - 1];
            return ListTile(
              key: ValueKey('my-region-$name'),
              leading: const Icon(Icons.place_outlined),
              title: Text(name),
              trailing: IconButton(
                key: ValueKey('my-region-delete-$name'),
                tooltip: l10n.rgnDeleteTooltip(name),
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(name),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.rgnMyRegionsIntro),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('my-region-name'),
                        controller: _name,
                        autocorrect: false,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _add(),
                        decoration: InputDecoration(
                          labelText: l10n.rgnNameLabel,
                          helperText: l10n.rgnNameHelp(maxMyRegionNameLength),
                          helperMaxLines: 3,
                          errorText: _error,
                          errorMaxLines: 3,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: FilledButton(
                        key: const ValueKey('my-region-add'),
                        onPressed: _add,
                        child: Text(l10n.add),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('my-region-fetch'),
                  icon: const Icon(Icons.travel_explore),
                  label: Text(l10n.rgnFetchTitle),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FetchRegionsScreen(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (names.isEmpty) Text(l10n.rgnNoRegionsYet),
              ],
            ),
          );
        },
      ),
    );
  }
}
