import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/hop_names.dart';
import '../app/path_flow.dart';
import '../app/path_graph.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'node_details.dart';
import 'path_map_screen.dart';

/// What went through one repeater on the paths heard: how much it passed
/// on, which repeaters came right before and after it, and the paths.
class PathFlowScreen extends ConsumerWidget {
  const PathFlowScreen({
    required this.radioKey,
    required this.hash,
    required this.paths,
    super.key,
  });

  final String radioKey;

  /// The repeater's short ID, in hex.
  final String hash;

  /// The paths of the period that was looked at.
  final List<HeardPathRow> paths;

  /// How many of the paths through it are listed.
  static const _mostPaths = 20;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final covered = ref.watch(coverModeProvider);
    final name = hopNamer(ref, radioKey, onlineLabel: l10n.foundOnline);
    final flow = flowThrough(hash, covered ? const [] : paths);
    final nodes = {
      for (final d
          in ref.watch(discoveredProvider(radioKey)).value ??
              const <DiscoveredData>[])
        if (d.type == NodeType.repeater.value && d.publicKey.startsWith(hash))
          d.publicKey: nodeFromDiscovered(d),
      for (final c
          in ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
        if (c.type == NodeType.repeater.value && c.publicKey.startsWith(hash))
          c.publicKey: nodeFromContact(c),
    }.values.toList();
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Semantics(
        header: true,
        child: Text(text, style: theme.textTheme.titleMedium),
      ),
    );
    String chain(HeardPathRow p) =>
        [for (final h in pathHops(p.hops)) name(h), l10n.you].join(' → ');
    return Scaffold(
      appBar: AppBar(title: Text(covered ? '' : name(hash))),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(l10n.grepPathPassed(flow.passed, flow.heard)),
          ),
          if (nodes.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                l10n.grepPathShared(
                  hash.toUpperCase(),
                  nodes.map((n) => n.name).join(', '),
                ),
              ),
            ),
          for (final node in nodes)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(l10n.grepPathDetails(node.name)),
              onTap: () => showNodeDetails(context, ref, node),
            ),
          heading(l10n.grepPathBefore),
          for (final r in flow.before)
            PassedOnTile(
              name: r.hash == networkSelf ? l10n.grepPathSender : name(r.hash),
              count: r.passed,
              outOf: flow.passed,
            ),
          heading(l10n.grepPathAfter),
          for (final r in flow.after)
            PassedOnTile(
              name: r.hash == networkSelf ? l10n.yourRadio : name(r.hash),
              count: r.passed,
              outOf: flow.passed,
            ),
          heading(l10n.grepPathRoutes),
          for (final p in flow.paths.take(_mostPaths))
            ListTile(
              dense: true,
              title: Text(chain(p)),
              trailing: Text('×${p.count}'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PathMapScreen(
                    radioKey: radioKey,
                    title: l10n.animTitle,
                    paths: [pathHops(p.hops)],
                    start: (label: l10n.animSomeone, at: null),
                    end: (
                      label: l10n.yourRadio,
                      at: radioSpot(ref.read(connectionProvider)),
                    ),
                    estimate: true,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A repeater with how many packets it passed on, and a bar to compare.
class PassedOnTile extends StatelessWidget {
  const PassedOnTile({
    required this.name,
    required this.count,
    required this.outOf,
    this.onTap,
    super.key,
  });

  final String name;
  final int count;

  /// What a full bar stands for.
  final int outOf;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(name),
    subtitle: ExcludeSemantics(
      child: LinearProgressIndicator(
        value: outOf == 0 ? 0 : (count / outOf).clamp(0, 1),
      ),
    ),
    trailing: Text('×$count'),
    onTap: onTap,
  );
}
