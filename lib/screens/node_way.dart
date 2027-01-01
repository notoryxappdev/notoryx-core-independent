import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/node_choices.dart';
import '../app/node_routes.dart';
import '../app/route_planner.dart';
import '../app/typed_trace.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';

/// A few words for a contact whose messages don't travel the automatic way,
/// or null for one whose do.
String? routeModeMark(AppLocalizations l10n, NodeRoute? route) =>
    switch (route?.mode) {
      null || RouteMode.automatic => null,
      RouteMode.flood => l10n.grepWayFlood,
      RouteMode.keep => l10n.grepWayKeep,
    };

/// What is wrong with typed repeater IDs, or null when nothing is.
String? typedPathProblemText(
  AppLocalizations l10n,
  TypedPathProblem? problem,
  int idBytes,
) => switch (problem) {
  TypedPathProblem.notHex => l10n.ttraceNotHex,
  TypedPathProblem.oddLength => l10n.ttraceOddLength(idBytes * 2),
  TypedPathProblem.mixed => l10n.ttraceMixed,
  TypedPathProblem.tooLong => l10n.ttraceTooLong,
  null => null,
};

/// Picks how messages to [contact] travel. [hops] is the route the radio
/// has now, which is the one to keep; null when it has none.
class NodeWayChoice extends ConsumerWidget {
  const NodeWayChoice({
    required this.radioKey,
    required this.contact,
    required this.hops,
    required this.name,
    super.key,
  });

  final String radioKey;
  final Contact contact;
  final List<String>? hops;

  /// The name of a hop from its hash.
  final String Function(String hash) name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final chosen =
        ref.watch(nodeRoutesProvider(radioKey)).value?[contact.publicKey] ??
        const NodeRoute.automatic();
    String words(List<String> hops) =>
        hops.isEmpty ? l10n.directNoRepeaters : hops.map(name).join(' → ');
    final kept = chosen.mode == RouteMode.keep
        ? splitHops(chosen.path, chosen.hashBytes)
        : hops;
    return RadioGroup<RouteMode>(
      groupValue: chosen.mode,
      onChanged: (mode) => setNodeRoute(
        ref.read(storeProvider),
        radioKey,
        contact.publicKey,
        switch (mode) {
          RouteMode.flood => const NodeRoute.flood(),
          RouteMode.keep when hops != null => NodeRoute.keep(
            routeBytes(hops!),
            hashBytes: routeHashBytes(contact),
          ),
          _ => const NodeRoute.automatic(),
        },
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Semantics(
              header: true,
              child: Text(
                l10n.grepWayTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            subtitle: Text(l10n.grepWaySafety),
          ),
          RadioListTile(
            key: const ValueKey('way-automatic'),
            value: RouteMode.automatic,
            title: Text(l10n.grepWayAuto),
            subtitle: Text(l10n.grepWayAutoDetail),
          ),
          RadioListTile(
            key: const ValueKey('way-flood'),
            value: RouteMode.flood,
            title: Text(l10n.grepWayFlood),
            subtitle: Text(l10n.grepWayFloodDetail),
          ),
          RadioListTile(
            key: const ValueKey('way-keep'),
            value: RouteMode.keep,
            enabled: kept != null,
            title: Text(l10n.grepWayKeep),
            subtitle: Text(
              kept == null
                  ? l10n.grepWayKeepNone
                  : l10n.grepWayKeepDetail(words(kept)),
            ),
          ),
        ],
      ),
    );
  }
}
