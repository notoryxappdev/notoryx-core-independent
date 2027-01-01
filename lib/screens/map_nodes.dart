import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/favourites_view.dart';
import '../app/guessed_places.dart';
import '../app/map_filter.dart';
import '../app/place_post.dart' show realPlace;
import '../app/remembered_nodes.dart';
import '../app/repeater_ids.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/shared_places.dart';
import '../app/stale_nodes.dart';
import '../app/telemetry.dart' show latestTelemetryProvider;
import '../l10n/l10n.dart';
import '../radio/radio.dart' show NodeType;
import 'node_details.dart';

/// The nodes that share a position: the ones the map draws, and the ones
/// the person's filters hide.
typedef MapNodes = ({
  List<NodeSummary> shown,
  List<NodeSummary> hidden,
  List<GuessedNode> guesses,
  List<GuessedNode> hiddenGuesses,
});

/// How many of them there are, guesses included.
extension MapNodeCounts on MapNodes {
  int get shownCount => shown.length + guesses.length;
  int get hiddenCount => hidden.length + hiddenGuesses.length;
}

/// A node without a position, and a guess where it is. The node itself
/// stays without one.
typedef GuessedNode = ({NodeSummary node, GuessedPlace guess});

/// The nodes of the radio [radioKey] for the map and for its list, which
/// always agree. Someone who called for help is never hidden.
MapNodes watchMapNodes(WidgetRef ref, String radioKey) {
  final filter = ref.watch(mapFilterProvider).value ?? const MapFilter();
  final favouritesOnly = ref.watch(favouritesOnlyProvider).value ?? false;
  final staleAfter =
      (ref.watch(staleAfterProvider).value ?? StaleAfter.fallback).after;
  final calls = ref.watch(helpCallsProvider(radioKey));
  // Only asked for when it matters.
  final read = filter.readings
      ? ref.watch(latestTelemetryProvider(radioKey)).value ?? const {}
      : const <String, Object>{};
  final now = ref.read(safetyClockProvider)();
  final guessed = {
    for (final g in ref.watch(guessedPlacesProvider(radioKey)))
      g.node.publicKey: g,
  };
  final shown = <NodeSummary>[], hidden = <NodeSummary>[];
  final guesses = <GuessedNode>[], hiddenGuesses = <GuessedNode>[];
  void sort(NodeSummary n) {
    final fits =
        (!favouritesOnly || n.favourite) &&
        filter.lets(
          publicKey: n.publicKey,
          type: n.type,
          lastAdvert: n.lastAdvert,
          isContact: n.isContact,
          now: now,
          staleAfter: staleAfter,
          hasReadings: read.containsKey(n.publicKey),
        );
    final drawn =
        fits || calledForHelp(calls, publicKey: n.publicKey, name: n.name);
    final lat = n.latitude, lon = n.longitude;
    if (lat != null && lon != null && realPlace(LatLng(lat, lon))) {
      (drawn ? shown : hidden).add(n);
    } else if (guessed[n.publicKey.toLowerCase()] case final guess?
        when lat == null) {
      (drawn ? guesses : hiddenGuesses).add((node: n, guess: guess));
    }
  }

  for (final c in ref.watch(contactsProvider(radioKey)).value ?? const []) {
    sort(nodeFromContact(c));
  }
  for (final d in ref.watch(discoveredProvider(radioKey)).value ?? const []) {
    sort(nodeFromDiscovered(d));
  }
  return (
    shown: shown,
    hidden: hidden,
    guesses: guesses,
    hiddenGuesses: hiddenGuesses,
  );
}

/// The short IDs that more than one repeater or room has, by the key of each
/// of them, while the person wants them marked.
Map<String, String> watchSharedIds(WidgetRef ref, String radioKey) {
  final on = ref.watch(
    mapFilterProvider.select((f) => f.value?.markSharedIds ?? false),
  );
  if (!on) return const {};
  final bytes = ref.watch(
    connectionProvider.select(
      (s) => s is Connected ? s.radio.device.pathHashBytes ?? 1 : 1,
    ),
  );
  final used = idsInUse([
    for (final n in ref.watch(rememberedNodesProvider(radioKey)))
      if (repeats(n.type)) n,
  ], bytes.clamp(1, 3));
  return {
    for (final MapEntry(key: id, value: nodes) in sharedIds(used))
      for (final n in nodes) n.publicKey: id,
  };
}

/// Draws every node again, and everyone in Contacts when only favourites
/// were chosen there.
Future<void> showEveryNode(WidgetRef ref) async {
  final store = ref.read(storeProvider);
  await changeMapFilter(ref, (now) => now.showingAll);
  if (ref.read(favouritesOnlyProvider).value ?? false) {
    await setFavouritesOnly(store, false);
  }
}

/// How many nodes are shown and hidden, with a way to show all of them, so
/// that nobody takes a filtered map for an empty mesh.
class MapNodeCount extends ConsumerWidget {
  const MapNodeCount({required this.nodes, super.key});

  final MapNodes nodes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final repeaters = [
      ...nodes.shown,
      for (final g in nodes.guesses) g.node,
    ].where((n) => n.type == NodeType.repeater);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(
          l10n.gmapCount(nodes.shownCount, nodes.hiddenCount, repeaters.length),
          key: const Key('map-node-count'),
        ),
        if (nodes.hiddenCount > 0)
          TextButton(
            key: const Key('map-show-all'),
            onPressed: () => showEveryNode(ref),
            child: Text(l10n.gmapShowAll),
          ),
      ],
    );
  }
}
