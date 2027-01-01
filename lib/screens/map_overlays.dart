import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/favourites_view.dart';
import '../app/map_filter.dart';
import '../app/units.dart' show distanceUnitProvider;
import '../app/stale_nodes.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import 'conversation_screen.dart';
import 'map_nodes.dart';
import 'node_avatar.dart';
import 'node_details.dart';
import 'server_screen.dart';
import 'traffic_layer.dart' show FrostedPanel;
import '../widgets/light_tap.dart';

/// The filters used most, one tap each, over the top of the map.
class MapChips extends ConsumerWidget {
  const MapChips({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final filter = ref.watch(mapFilterProvider).value ?? const MapFilter();
    final favourites = ref.watch(favouritesOnlyProvider).value ?? false;
    final canBeStale =
        (ref.watch(staleAfterProvider).value ?? StaleAfter.fallback).after !=
        null;
    void change(MapFilter Function(MapFilter now) to) =>
        changeMapFilter(ref, to);
    void heard(MapHeard when) =>
        change((f) => f.copyWith(heard: f.heard == when ? MapHeard.any : when));
    final onlyRepeaters = filter.repeaters && !filter.people && !filter.others;
    final onlyPeople = filter.people && !filter.repeaters && !filter.others;
    final chips = <(String, String, bool, VoidCallback)>[
      (
        'all',
        l10n.uishMapAll,
        !filter.hides && !favourites,
        () => showEveryNode(ref),
      ),
      (
        'hour',
        l10n.gmapHeardHour,
        filter.heard == MapHeard.hour,
        () => heard(MapHeard.hour),
      ),
      (
        'today',
        l10n.gmapHeardToday,
        filter.heard == MapHeard.today,
        () => heard(MapHeard.today),
      ),
      if (canBeStale)
        (
          'stale',
          l10n.gmapHeardStale,
          filter.heard == MapHeard.stale,
          () => heard(MapHeard.stale),
        ),
      (
        'repeaters',
        l10n.gmapRepeaters,
        onlyRepeaters,
        () => change(
          (f) => f.copyWith(
            repeaters: true,
            people: onlyRepeaters,
            others: onlyRepeaters,
          ),
        ),
      ),
      (
        'people',
        l10n.gmapPeople,
        onlyPeople,
        () => change(
          (f) => f.copyWith(
            people: true,
            repeaters: onlyPeople,
            others: onlyPeople,
          ),
        ),
      ),
      (
        'readings',
        l10n.uishMapReadings,
        filter.readings,
        () => change((f) => f.copyWith(readings: !f.readings)),
      ),
    ];
    return SingleChildScrollView(
      key: const Key('map-chips'),
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: 6,
        children: [
          for (final (id, label, on, tap) in chips)
            FilterChip(
              key: Key('map-chip-$id'),
              showCheckmark: false,
              label: Text(label),
              selected: on,
              onSelected: ticked((_) => tap()),
            ),
        ],
      ),
    );
  }
}

/// How many nodes are on the map. Unfolds into the figures by kind and what
/// the marks mean.
class MapCountCard extends StatefulWidget {
  const MapCountCard({required this.nodes, super.key});

  final MapNodes nodes;

  @override
  State<MapCountCard> createState() => _MapCountCardState();
}

class _MapCountCardState extends State<MapCountCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final nodes = widget.nodes;
    final scheme = Theme.of(context).colorScheme;
    final drawn = [...nodes.shown, for (final g in nodes.guesses) g.node];
    int count(bool Function(NodeType type) kind) =>
        drawn.where((n) => kind(n.type)).length;
    final repeaters = count((t) => t == NodeType.repeater);
    final others = count((t) => t == NodeType.room || t == NodeType.sensor);
    return Card(
      margin: EdgeInsets.zero,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: nodes.hiddenCount > 0
                      ? MapNodeCount(nodes: nodes)
                      : Text(
                          l10n.uishMapNodes(nodes.shownCount),
                          key: const Key('map-node-total'),
                        ),
                ),
                IconButton(
                  key: const Key('map-count-open'),
                  tooltip: l10n.uishMapLegend,
                  isSelected: _open,
                  icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
                  onPressed: () => setState(() => _open = !_open),
                ),
              ],
            ),
            if (_open) ...[
              Text('${l10n.gmapPeople}: ${drawn.length - repeaters - others}'),
              Text('${l10n.gmapRepeaters}: $repeaters'),
              Text('${l10n.gmapOthers}: $others'),
              const SizedBox(height: 8),
              _Meaning(
                mark: _Dot(
                  colour: scheme.primaryContainer,
                  ring: scheme.primary,
                ),
                text: l10n.uishMapRound,
              ),
              _Meaning(
                mark: _Dot(
                  colour: scheme.primaryContainer,
                  ring: scheme.primary,
                  square: true,
                ),
                text: l10n.uishMapSquare,
              ),
              _Meaning(
                mark: _Dot(
                  colour: scheme.primaryContainer,
                  ring: mapRecentRing,
                  width: 3,
                ),
                text: l10n.uishMapRing,
              ),
              _Meaning(
                mark: _Dot(
                  colour: scheme.surfaceContainerHighest,
                  ring: scheme.outline,
                ),
                text: l10n.uishMapGrey,
              ),
              _Meaning(
                mark: Opacity(
                  opacity: 0.45,
                  child: _Dot(
                    colour: scheme.primaryContainer,
                    ring: scheme.primary,
                  ),
                ),
                text: l10n.gmapHeardStale,
              ),
              const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}

/// The ring round a node heard in the last hour.
const mapRecentRing = Color(0xFF3DDC84);

class _Meaning extends StatelessWidget {
  const _Meaning({required this.mark, required this.text});

  final Widget mark;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        ExcludeSemantics(child: mark),
        Flexible(child: Text(text)),
      ],
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot({
    required this.colour,
    required this.ring,
    this.width = 2,
    this.square = false,
  });

  final Color colour, ring;
  final double width;
  final bool square;

  @override
  Widget build(BuildContext context) => Container(
    width: 18,
    height: 18,
    decoration: BoxDecoration(
      color: colour,
      borderRadius: BorderRadius.circular(square ? 5 : 9),
      border: Border.all(color: ring, width: width),
    ),
  );
}

/// Zooms in and out, for one hand, gloves and trackpads.
class MapZoomButtons extends StatelessWidget {
  const MapZoomButtons({required this.onZoom, super.key});

  /// Called with 1 for closer and -1 for further away.
  final void Function(int step) onZoom;

  @override
  Widget build(BuildContext context) => FrostedPanel(
    radius: 24,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const Key('map-zoom-in'),
          tooltip: context.l10n.terrainZoomIn,
          icon: const Icon(Icons.add),
          onPressed: () => onZoom(1),
        ),
        IconButton(
          key: const Key('map-zoom-out'),
          tooltip: context.l10n.terrainZoomOut,
          icon: const Icon(Icons.remove),
          onPressed: () => onZoom(-1),
        ),
      ],
    ),
  );
}

/// A tapped node in a few lines along the bottom, with the map still in
/// sight. The rest is one tap further.
class MapNodeCard extends ConsumerWidget {
  const MapNodeCard({
    required this.node,
    required this.onClose,
    this.from,
    this.reading,
    super.key,
  });

  final NodeSummary node;
  final VoidCallback onClose;

  /// The person's own radio, for the distance.
  final LatLng? from;

  /// Its latest readings.
  final String? reading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final at = node.latitude == null
        ? null
        : LatLng(node.latitude!, node.longitude!);
    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    return Semantics(
      container: true,
      liveRegion: true,
      child: Card(
        margin: EdgeInsets.zero,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                spacing: 10,
                children: [
                  NodeAvatar(
                    publicKey: node.publicKey,
                    name: node.name,
                    type: node.type,
                  ),
                  Expanded(
                    child: Text(
                      node.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const Key('map-card-close'),
                    tooltip: l10n.close,
                    icon: const Icon(Icons.close),
                    onPressed: onClose,
                  ),
                ],
              ),
              Text(
                [
                  '${l10n.lastAdvertLabel}: '
                      '${timeAgo(node.lastAdvert, DateTime.now(), l10n)}',
                  node.isContact
                      ? routeText(node.outPathLength, l10n)
                      : l10n.kindHeardNotAdded(nodeKind(node.type, l10n)),
                  if (at != null && from != null)
                    distanceText(from!, at, ref.watch(distanceUnitProvider)),
                  ?reading,
                ].join(' · '),
                style: TextStyle(color: p.muted, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  if (node.isContact && node.type == NodeType.chat)
                    FilledButton(
                      key: const Key('map-card-message'),
                      onPressed: () => open(
                        ConversationScreen(
                          thread: Threads.direct(node.publicKey),
                          title: node.name,
                        ),
                      ),
                      child: Text(l10n.message),
                    )
                  else if (node.isContact &&
                      (node.type == NodeType.repeater ||
                          node.type == NodeType.room))
                    FilledButton(
                      key: const Key('map-card-open'),
                      onPressed: () => open(ServerScreen(node: node)),
                      child: Text(l10n.open),
                    ),
                  OutlinedButton(
                    key: const Key('map-card-details'),
                    onPressed: () =>
                        showNodeDetails(context, ref, node, from: from),
                    child: Text(l10n.uishDetails),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
