import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/compass.dart';
import '../app/distance_text.dart';
import '../app/node_import.dart' show unprovenKeysProvider;
import '../app/places.dart';
import '../app/position.dart';
import '../app/range_rings.dart' show DistanceUnit, metresBetween;
import '../l10n/l10n.dart';
import '../presets/area_presets_provider.dart' show radioPositionProvider;
import 'guesses_layer.dart';
import 'map_nodes.dart';
import 'node_avatar.dart';
import 'node_details.dart';
import 'places_screen.dart' show showWaypoint;

/// Something on the map and how far it is. [metres] is null when the
/// person's own position isn't known.
typedef Placed<T> = ({T item, LatLng at, double? metres});

/// [items] nearest to [me] first, or by name when that isn't known. Equal
/// distances go by name too.
List<Placed<T>> nearestFirst<T>(
  Iterable<T> items, {
  required LatLng? me,
  required LatLng Function(T item) at,
  required String Function(T item) name,
}) {
  final out = [
    for (final item in items)
      (
        item: item,
        at: at(item),
        metres: me == null ? null : metresBetween(me, at(item)),
      ),
  ];
  return out..sort((a, b) {
    final byDistance = (a.metres ?? 0).compareTo(b.metres ?? 0);
    return byDistance != 0
        ? byDistance
        : name(a.item).toLowerCase().compareTo(name(b.item).toLowerCase());
  });
}

/// What is on the map, as a list: easier than hunting for pins, and
/// readable with a screen reader. Nodes nearest first, then the person's
/// waypoints.
class MapListScreen extends ConsumerStatefulWidget {
  const MapListScreen({required this.radioKey, this.onShowMap, super.key});

  final String radioKey;

  /// Set when the list stands in for the map on its tab: shows the map.
  final VoidCallback? onShowMap;

  @override
  ConsumerState<MapListScreen> createState() => _MapListScreenState();
}

class _MapListScreenState extends ConsumerState<MapListScreen> {
  LatLng? _phone;

  @override
  void initState() {
    super.initState();
    _findPhone();
  }

  /// Uses the phone's position if that's already allowed; never asks.
  Future<void> _findPhone() async {
    final here = await ref.read(allowedPhonePositionProvider)();
    if (mounted && here != null) setState(() => _phone = here);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // The same nodes as the map, with the same filters.
    final sorted = watchMapNodes(ref, widget.radioKey);
    final sharedIds = watchSharedIds(ref, widget.radioKey);
    final guesses = sorted.guesses;
    final unproven = ref.watch(unprovenKeysProvider(widget.radioKey));
    final radio = ref.watch(radioPositionProvider);
    final me = radio == null ? _phone : LatLng(radio.lat, radio.lon);
    final nodes = nearestFirst<NodeSummary>(
      sorted.shown,
      me: me,
      at: (n) => LatLng(n.latitude!, n.longitude!),
      name: (n) => n.name,
    );
    final kept = ref.watch(placesProvider).value?.waypoints ?? const [];
    final waypoints = nearestFirst<Waypoint>(
      kept,
      me: me,
      at: (w) => w.at,
      name: (w) => w.name,
    );
    final unit = ref.watch(distanceUnitProvider);
    final points = l10n.compassPoints.split(',');
    // Two headings, and a line of text where a part has nothing in it.
    // Guesses come after the nodes.
    final sure = nodes.isEmpty ? 1 : nodes.length;
    final nodeRows = sure + guesses.length;
    final waypointRows = waypoints.isEmpty ? 1 : waypoints.length;
    final list = ListView.builder(
      itemCount: 2 + nodeRows + waypointRows,
      itemBuilder: (context, i) {
        if (i == 0) {
          return _Heading(
            l10n.mapdlListNodes,
            note: radio != null
                ? l10n.mapdlListFromRadio
                : me != null
                ? l10n.mapdlListFromPhone
                : l10n.mapdlListByName,
            below: sorted.hiddenCount == 0 ? null : MapNodeCount(nodes: sorted),
          );
        }
        if (i > sure && i <= nodeRows) {
          final g = guesses[i - sure - 1];
          return ListTile(
            key: ValueKey('map-list-guess-${g.node.publicKey}'),
            leading: const Icon(Icons.question_mark),
            title: Text(g.node.name),
            subtitle: Text(guessText(l10n, g.guess)),
            onTap: () => showGuessedNode(context, ref, g),
          );
        }
        if (i <= sure) {
          if (nodes.isEmpty) return _Nothing(l10n.mapdlListNoNodes);
          final (:item, :at, :metres) = nodes[i - 1];
          return ListTile(
            key: ValueKey('map-list-node-${item.publicKey}'),
            leading: NodeAvatar(
              publicKey: item.publicKey,
              name: item.name,
              type: item.type,
            ),
            title: Text(item.name),
            subtitle: Text(
              [
                if (metres != null) _where(me!, at, metres, unit, points),
                timeAgo(item.lastAdvert, DateTime.now(), l10n),
                item.isContact
                    ? routeText(item.outPathLength, l10n)
                    : l10n.kindHeardNotAdded(nodeKind(item.type, l10n)),
                if (unproven.contains(item.publicKey)) l10n.nodeioMark,
                if (sharedIds[item.publicKey.toLowerCase()] case final id?)
                  l10n.gmapSharedId(id.toUpperCase()),
              ].join(' · '),
            ),
            onTap: () => showNodeDetails(context, ref, item, from: me),
          );
        }
        if (i == nodeRows + 1) return _Heading(l10n.placesWaypoints);
        if (waypoints.isEmpty) return _Nothing(l10n.placesNoWaypoints);
        final (:item, :at, :metres) = waypoints[i - nodeRows - 2];
        return ListTile(
          key: ValueKey('map-list-waypoint-${item.id}'),
          leading: const Icon(Icons.place_outlined),
          title: Text(item.name),
          subtitle: metres == null && item.note.isEmpty
              ? null
              : Text(
                  [
                    if (metres != null) _where(me!, at, metres, unit, points),
                    if (item.note.isNotEmpty) item.note,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
          onTap: () => showWaypoint(context, item, kept.indexOf(item)),
        );
      },
    );
    if (widget.onShowMap case final showMap?) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: OutlinedButton.icon(
              key: const ValueKey('map-list-show-map'),
              icon: const Icon(Icons.map_outlined),
              label: Text(l10n.uishShowMap),
              onPressed: showMap,
            ),
          ),
          Expanded(child: list),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mapdlListTitle)),
      body: list,
    );
  }

  /// "1.2 km NE".
  static String _where(
    LatLng me,
    LatLng at,
    double metres,
    DistanceUnit unit,
    List<String> points,
  ) => metres < 1
      ? shownDistance(metres, unit)
      : '${shownDistance(metres, unit)} '
            '${points[compassPointIndex(bearingDegrees(me, at))]}';
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.note, this.below});

  final String text;
  final String? note;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(text, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (note case final note?)
          Text(note, style: Theme.of(context).textTheme.bodySmall),
        ?below,
      ],
    ),
  );
}

class _Nothing extends StatelessWidget {
  const _Nothing(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.all(16), child: Text(text));
}
