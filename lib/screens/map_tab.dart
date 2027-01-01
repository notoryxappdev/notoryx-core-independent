import '../app/units.dart';
import 'corridor_preview_screen.dart';
import 'trace_pick_screen.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/area_messages.dart' show areaOfferedProvider;
import '../app/cover_mode.dart';
import '../app/favourites_view.dart';
import '../app/connection.dart';
import '../app/map_cache.dart';
import '../app/map_clusters.dart';
import '../app/map_download.dart' show mapAreaPathsProvider;
import '../app/map_packs.dart';
import '../app/telemetry.dart';
import '../app/track_log.dart';
import '../app/traffic.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import '../app/hop_names.dart';
import '../app/node_look.dart';
import '../app/path_graph.dart';
import '../app/places.dart';
import 'manage_actions.dart';
import 'node_details.dart';
import 'line_of_sight_screen.dart';
import 'map_download_screen.dart';
import 'map_list_screen.dart';
import 'map_packs_screen.dart';
import 'zone_alerts_screen.dart';
import 'track_log_screen.dart';
import 'tak_layer.dart';
import 'traffic_layer.dart';
import 'packet_log_screen.dart';
import 'places_layer.dart';
import 'coverage_page.dart';
import 'dead_zones_layer.dart';
import '../app/position.dart';
import '../app/range_rings.dart';
import '../app/stale_nodes.dart';
import 'range_rings_layer.dart';
import '../app/guessed_places.dart' show GuessedPlace;
import '../app/map_filter.dart';
import '../app/map_place.dart';
import '../app/map_view.dart';
import '../app/shared_places.dart';
import 'guesses_layer.dart';
import 'map_filter_sheet.dart';
import 'map_hold.dart';
import 'map_look.dart';
import 'map_nodes.dart';
import 'map_overlays.dart';
import 'shared_places_layer.dart';
import '../l10n/l10n.dart';
import '../app/wardrive.dart';
import 'wardrive_screen.dart';
import '../app/team_tracking.dart' show setTeamLayer, teamLayerProvider;
import 'team_tracking_screen.dart' show TeamLayer;
import '../app/demo_mode.dart';
import 'demo_gate.dart';

export '../app/position.dart' show phonePositionProvider;

/// The map's base tiles, saved as they're viewed so they work offline
/// later. Tests replace this with nothing so they don't hit the network.
final mapTilesProvider = Provider<Widget?>((ref) {
  if (ref.watch(demoModeProvider)) return const DemoMapNote();
  // Wait for the saved tiles: the first tile layer fixes where they live.
  final cache = ref.watch(mapCacheProvider).value;
  if (cache == null) return null;
  final client = OfflineTileClient(cache);
  ref.onDispose(client.close);
  final network = NetworkTileProvider(
    cachingProvider: cache,
    httpClient: client,
  );
  // An offline map pack in use is drawn first, online tiles fill the rest.
  final pack = ref.watch(activeMapPackPathProvider).value;
  final areas = ref.watch(mapAreaPathsProvider).value ?? const [];
  final saved = [?pack, ...areas];
  final layer = MapLook(
    tiles: TileLayer(
      key: ValueKey(saved.join('\n')),
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.bastionmesh.notoryx_core',
      maxZoom: 19,
      tileProvider: saved.reversed.fold<TileProvider>(
        network,
        (rest, path) => MapPackTileProvider(path, rest),
      ),
    ),
  );
  return areas.isEmpty ? layer : DownloadedMapTiles(tiles: layer);
});

/// Contacts and nodes heard nearby that share a position, plus this radio
/// and (on request) the phone. Tap a marker for details.
class MapTab extends ConsumerStatefulWidget {
  const MapTab({required this.radioKey, super.key});

  final String radioKey;

  @override
  ConsumerState<MapTab> createState() => _MapTabState();
}

class _MapTabState extends ConsumerState<MapTab> {
  /// Width kept clear down the right for the toolbar and its margin.
  static const _toolbarRoom = 84.0;

  /// The traffic card's height until it has been measured.
  static const _trafficCardGuess = 120.0;

  /// Space between the traffic card and the bottom of the map.
  static const _trafficCardMargin = 12.0;

  /// The traffic card's height when it was last laid out, so the range
  /// rings can keep clear of it. Null until measured.
  double? _trafficCardHeight;
  final _trafficCardKey = GlobalKey();

  /// Reads the traffic card's height after this frame, and rebuilds only
  /// when it changed, so the rings follow the card as its text grows.
  void _measureTrafficCard() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _trafficCardKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final height = box.size.height;
      if (height != _trafficCardHeight) {
        setState(() => _trafficCardHeight = height);
      }
    });
  }

  final _map = MapController();
  LatLng? _phone;
  bool _locating = false;

  /// The key of a node the filters hide that was picked in the search.
  String? _revealed;

  /// The map's zoom in half steps, for clustering; null until it's shown.
  double? _zoom;

  /// The tapped node, shown in a card over the map.
  NodeSummary? _picked;

  /// Whether someone with a screen reader asked for the map itself.
  bool _mapAnyway = false;

  /// Where the map was left, looked up with each build: another radio has a
  /// place of its own.
  late MapPlace _place;

  /// Shows [node] in the card. A screen reader gets the whole page, as
  /// there is no map to keep in sight.
  void _pick(NodeSummary node, LatLng? radio) {
    if (MediaQuery.accessibleNavigationOf(context)) {
      unawaited(showNodeDetails(context, ref, node, from: radio));
    } else {
      setState(() => _picked = node);
    }
  }

  void _zoomBy(int step) => _map.move(
    _map.camera.center,
    (_map.camera.zoom + step).clamp(1, 19).toDouble(),
  );

  /// Keeps where the map was moved or fitted to. Where it merely opened isn't
  /// kept: with no positions yet that is the whole world, and it would open
  /// there again instead of on the nodes.
  void _onMove(MapCamera camera) {
    _place.last = (
      centre: camera.center,
      zoom: camera.zoom,
      rotation: camera.rotation,
    );
    _followZoom(camera);
  }

  void _followZoom(MapCamera camera) {
    final zoom = (camera.zoom * 2).floorToDouble() / 2;
    if (zoom != _zoom && mounted) setState(() => _zoom = zoom);
  }

  /// Resolves a short hop [hash] to a map position by prefix-matching
  /// against the full public keys in [positions].
  LatLng? _resolveHop(String hash, Map<String, LatLng> positions) {
    final id = hash.toLowerCase();
    for (final entry in positions.entries) {
      if (entry.key.startsWith(id)) return entry.value;
    }
    return null;
  }

  /// The connected radio's own position, if it has one.
  LatLng? _radioPosition() {
    ref.watch(connectionProvider);
    return _radioAt();
  }

  LatLng? _radioAt() {
    final state = ref.read(connectionProvider);
    if (state is! Connected) return null;
    final self = state.radio.self;
    return self.latitude == null
        ? null
        : LatLng(self.latitude!, self.longitude!);
  }

  Future<void> _goToPhone() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _locating = true);
    try {
      final here = await ref.read(phonePositionProvider)();
      if (!mounted) return;
      if (here == null) {
        messenger.showSnackBar(
          SnackBar(content: Text(context.l10n.locationIsOffOrNotAllowed)),
        );
        return;
      }
      setState(() => _phone = here);
      _map.move(here, 14);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Hands the nodes this map knows to the traffic layer, so heard paths
  /// can be named and placed.
  void _shareWithTraffic(
    List<Contact> contacts,
    List<DiscoveredData> heard,
    LatLng? radio,
  ) {
    final state = ref.read(connectionProvider);
    final self = state is Connected ? state.radio.self : null;
    LatLng? at(double? lat, double? lon) =>
        lat == null || lon == null ? null : LatLng(lat, lon);
    ref.read(trafficProvider.notifier).place = (
      nodes: [
        for (final c in contacts)
          (
            publicKey: c.publicKey,
            name: c.name,
            at: at(c.latitude, c.longitude),
          ),
        for (final d in heard)
          (
            publicKey: d.publicKey,
            name: d.name,
            at: at(d.latitude, d.longitude),
          ),
      ],
      self: self == null
          ? null
          : (publicKey: self.publicKey.hex, name: self.name, at: radio),
    );
  }

  /// Whether [node] advertised in the last hour.
  bool _recentlyHeard(NodeSummary node) {
    if (node.lastAdvert <= 0) return false;
    final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - node.lastAdvert;
    return age >= 0 && age < 3600;
  }

  /// Turns the range rings on or off, and says so when there's no position
  /// to centre them on.
  void _toggleRings({required bool on, required LatLng? centre}) {
    unawaited(setRangeRings(ref, on));
    if (on && centre == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.rangeRingsNoPosition)),
      );
    }
  }

  /// Zooms in on a cluster until its pins come apart.
  void _openCluster(MapCluster<NodeSummary> cluster) {
    final points = [
      for (final n in cluster.items) LatLng(n.latitude!, n.longitude!),
    ];
    final bounds = LatLngBounds.fromPoints(points);
    if (bounds.north == bounds.south && bounds.east == bounds.west) {
      _map.move(cluster.at, clusterUntilZoom);
      return;
    }
    _map.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.all(72),
        maxZoom: clusterUntilZoom,
      ),
    );
  }

  /// Keeps the nodes clear of the chips and the count over the map, where
  /// it is high enough for that.
  static EdgeInsets _fitPadding(double height) => EdgeInsets.fromLTRB(
    48,
    math.min(128, height / 4),
    96,
    math.min(56, height / 8),
  );

  void _fitAll(List<LatLng> points) {
    if (points.length == 1) {
      _map.move(points.single, 13);
      return;
    }
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: points,
        padding: _fitPadding(_map.camera.nonRotatedSize.height),
        maxZoom: 15,
      ),
    );
  }

  Future<void> _search(BuildContext context, MapNodes nodes) async {
    final picked = await showModalBottomSheet<_Found>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NodeSearchSheet(nodes: nodes),
    );
    if (picked == null || !context.mounted) return;
    if (picked.guess case final guess?) {
      _map.move(guess.about, 14);
      if (picked.hidden) setState(() => _revealed = picked.node.publicKey);
      await showGuessedNode(context, ref, (
        node: picked.node,
        guess: guess,
      ), note: picked.hidden ? context.l10n.gmapHiddenByFilter : null);
      return;
    }
    final node = picked.node;
    _map.move(LatLng(node.latitude!, node.longitude!), 14);
    if (!picked.hidden) return;
    setState(() => _revealed = node.publicKey);
    await showNodeDetails(
      context,
      ref,
      node,
      from: _radioAt(),
      note: context.l10n.gmapHiddenByFilter,
    );
  }

  List<_MapOption> _options(
    BuildContext context, {
    required LatLng? radio,
    required bool favouritesOnly,
    required bool tracking,
    required bool rings,
    required LatLng? me,
  }) {
    final l10n = context.l10n;
    final teamShown = ref.watch(teamLayerProvider).value ?? true;
    void push(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));
    final places = ref.watch(placesLayerProvider).value ?? true;
    final shared = ref.watch(sharedPlacesLayerProvider).value ?? true;
    return [
      if (radio != null)
        _MapOption(
          'map-radio',
          Icons.router,
          l10n.goToMyRadio,
          () => _map.move(radio, 13),
        ),
      _MapOption(
        'map-range-rings',
        rings ? Icons.track_changes : Icons.adjust,
        rings ? l10n.rangeRingsHide : l10n.rangeRingsShow,
        () => _toggleRings(on: !rings, centre: me),
      ),
      _MapOption(
        'map-places-layer',
        places ? Icons.place : Icons.place_outlined,
        places ? l10n.placesMapHide : l10n.placesMapShow,
        () => setPlacesLayer(ref.read(storeProvider), !places),
      ),
      if (!ref.watch(coverModeProvider))
        _MapOption(
          'map-shared-places',
          shared ? Icons.pin_drop : Icons.pin_drop_outlined,
          shared ? l10n.gmapSharedHide : l10n.gmapSharedShow,
          () => setSharedPlacesLayer(ref.read(storeProvider), !shared),
        ),
      _MapOption(
        'map-here',
        Icons.center_focus_strong,
        l10n.gmapHere,
        () => showMapPlace(context, ref, _map.camera.center),
      ),
      _MapOption(
        'map-team',
        teamShown ? Icons.groups_2 : Icons.groups_2_outlined,
        teamShown ? l10n.teamLayerHide : l10n.teamLayerShow,
        () => setTeamLayer(ref.read(storeProvider), !teamShown),
      ),
      _MapOption(
        'map-packs',
        Icons.layers_outlined,
        l10n.offlineMapPacks,
        () => push(const MapPacksScreen()),
      ),
      _MapOption(
        'map-list',
        Icons.format_list_bulleted,
        l10n.mapdlListTitle,
        () => push(MapListScreen(radioKey: widget.radioKey)),
      ),
      if (!ref.watch(coverModeProvider))
        _MapOption(
          'map-download',
          Icons.download_outlined,
          l10n.mapdlTitle,
          () => push(const MapDownloadScreen()),
        ),
      // Left out under the cover: it would ask for the PIN.
      if (!ref.watch(coverModeProvider))
        _MapOption(
          'map-zones',
          Icons.radar,
          l10n.zoneAlerts,
          () => push(const ZoneAlertsScreen()),
        ),
      _MapOption(
        'map-favourites-only',
        favouritesOnly ? Icons.star : Icons.star_outline,
        favouritesOnly ? l10n.showEveryone : l10n.favouritesOnly,
        () => setFavouritesOnly(ref.read(storeProvider), !favouritesOnly),
      ),
      _MapOption(
        'map-wardrive',
        ref.watch(wardriveProvider) == null
            ? Icons.cell_tower
            : Icons.radio_button_on,
        l10n.wardrive,
        () => push(const WardriveScreen()),
      ),
      _MapOption(
        'map-coverage',
        Icons.hexagon_outlined,
        l10n.covPageTitle,
        () => push(const CoveragePage()),
      ),
      _MapOption(
        'map-trace',
        Icons.timeline,
        l10n.ttracePick,
        () => push(const TracePickScreen()),
      ),
      if (ref.watch(areaOfferedProvider))
        _MapOption(
          'map-corridor',
          Icons.linear_scale,
          l10n.corridorTitle,
          () => push(const CorridorPreviewScreen()),
        ),
      _MapOption(
        'map-track',
        tracking ? Icons.radio_button_on : Icons.route,
        tracking ? l10n.recordingTrack : l10n.trackLog,
        () => push(const TrackLogScreen()),
      ),
      _MapOption(
        'map-line-of-sight',
        Icons.terrain,
        l10n.lineOfSight,
        () => push(const LineOfSightScreen()),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final contacts =
        ref.watch(contactsProvider(widget.radioKey)).value ?? const [];
    final units = ref.watch(unitsProvider);
    final favouritesOnly = ref.watch(favouritesOnlyProvider).value ?? false;
    final heard =
        ref.watch(discoveredProvider(widget.radioKey)).value ?? const [];
    final sorted = watchMapNodes(ref, widget.radioKey);
    final nodes = [
      ...sorted.shown,
      // One found by searching is drawn though a filter hides it.
      for (final n in sorted.hidden)
        if (n.publicKey == _revealed) n,
    ];
    final sharedIds = watchSharedIds(ref, widget.radioKey);
    final view = ref.watch(mapViewProvider).value ?? usualMapView;
    final filtered =
        favouritesOnly || (ref.watch(mapFilterProvider).value?.hides ?? false);
    final latest =
        ref.watch(latestTelemetryProvider(widget.radioKey)).value ?? const {};
    final activeTrack = ref.watch(trackRecorderProvider);
    final trail = activeTrack == null
        ? const <LatLng>[]
        : [
            for (final p
                in ref.watch(trackPointsProvider(activeTrack)).value ??
                    const <TrackPoint>[])
              LatLng(p.latitude, p.longitude),
          ];
    final radio = _radioPosition();
    final heardPaths =
        ref.watch(heardPathsProvider(widget.radioKey)).value ?? const [];
    final hints = hopHints(ref, widget.radioKey);
    final pathLines = <Polyline>[];
    if (radio != null) {
      final seen = <String>{};
      for (final row in heardPaths) {
        final hops = pathHops(row.hops);
        if (hops.isEmpty || !seen.add(row.hops)) continue;
        // Build the chain from this radio outward: nearest hop first.
        final pts = <LatLng>[radio];
        var full = true;
        for (final hash in hops.reversed) {
          final pos = _resolveHop(hash, hints.positions);
          if (pos == null) {
            full = false;
            break;
          }
          pts.add(pos);
        }
        if (full && pts.length > 1) {
          pathLines.add(
            Polyline(
              points: pts,
              strokeWidth: 2,
              color: Colors.orange.withAlpha(160),
            ),
          );
        }
      }
    }
    // "Me" on the map: the phone once located, otherwise the radio.
    final me = _phone ?? radio;
    final rings = ref.watch(rangeRingsProvider).value ?? false;
    final staleAfter =
        (ref.watch(staleAfterProvider).value ?? StaleAfter.fallback).after;
    final now = DateTime.now();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final traffic = ref.watch(trafficProvider);
    if (traffic.on) _measureTrafficCard();
    _shareWithTraffic(contacts, heard, radio);
    final tiles = ref.watch(mapTilesProvider);
    final zoom = _zoom;
    final grouping = zoom != null && zoom < clusterUntilZoom;
    final clusters = clusterPins(
      nodes,
      position: (n) => LatLng(n.latitude!, n.longitude!),
      project: (at) => const Epsg3857().latLngToOffset(at, zoom ?? 0),
      // Until the map is shown, or when zoomed right in, nothing groups.
      radius: grouping ? clusterRadius : -1,
    );
    final points = [
      for (final n in nodes) LatLng(n.latitude!, n.longitude!),
      ?radio,
    ];

    if (MediaQuery.accessibleNavigationOf(context) && !_mapAnyway) {
      return MapListScreen(
        radioKey: widget.radioKey,
        onShowMap: () => setState(() => _mapAnyway = true),
      );
    }

    final left = (_place = ref.watch(mapPlaceProvider)).last;
    // With what is known now, as the card can stay open for long.
    final picked = _picked == null
        ? null
        : nodes.where((n) => n.publicKey == _picked!.publicKey).firstOrNull ??
              _picked;
    // Above the traffic card, once it is known how tall that is.
    final zoomBottom = traffic.on
        ? _trafficCardMargin + (_trafficCardHeight ?? _trafficCardGuess) + 8
        : 12.0;
    return LayoutBuilder(
      builder: (context, room) => Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter:
                  left?.centre ??
                  radio ??
                  (points.isEmpty ? const LatLng(20, 0) : points.first),
              initialZoom:
                  left?.zoom ?? (radio != null || points.isNotEmpty ? 10 : 2),
              initialRotation: left?.rotation ?? 0,
              initialCameraFit: left == null && points.length > 1
                  ? CameraFit.coordinates(
                      coordinates: points,
                      padding: _fitPadding(room.maxHeight),
                      maxZoom: 13,
                    )
                  : null,
              onMapReady: () => _followZoom(_map.camera),
              onPositionChanged: (camera, _) => _onMove(camera),
              onTap: (_, _) {
                if (_picked != null) setState(() => _picked = null);
              },
              onLongPress: (_, at) => showMapPlace(context, ref, at),
              onSecondaryTap: (_, at) => showMapPlace(context, ref, at),
            ),
            children: [
              ?tiles,
              if (trail.length > 1)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: trail,
                      strokeWidth: 4,
                      color: scheme.primary,
                    ),
                  ],
                ),
              if (pathLines.isNotEmpty) PolylineLayer(polylines: pathLines),
              const PlacesLayer(),
              SharedPlacesLayer(radioKey: widget.radioKey),
              const DeadZonesLayer(),
              if (rings && me != null)
                RangeRingsLayer(
                  centre: me,
                  unit: ref.watch(distanceUnitProvider),
                  // The toolbar down the right (and the traffic card along
                  // the bottom, when it's on) sit over the map.
                  covered: EdgeInsets.fromLTRB(
                    8,
                    // The chips, where the map is high enough to spare it.
                    room.maxHeight < 400 ? 8 : 56,
                    _toolbarRoom,
                    traffic.on
                        ? _trafficCardMargin +
                              (_trafficCardHeight ?? _trafficCardGuess) +
                              8
                        : 8,
                  ),
                ),
              const TrafficLayer(),
              TeamLayer(radioKey: widget.radioKey),
              GuessesLayer(
                guesses: [
                  ...sorted.guesses,
                  for (final g in sorted.hiddenGuesses)
                    if (g.node.publicKey == _revealed) g,
                ],
                onTap: (g) => showGuessedNode(context, ref, g),
              ),
              MarkerLayer(
                markers: [
                  for (final cluster in clusters)
                    if (cluster.items.length > 1)
                      Marker(
                        point: cluster.at,
                        width: 48,
                        height: 48,
                        child: _ClusterMarker(
                          count: cluster.items.length,
                          onTap: () => _openCluster(cluster),
                        ),
                      ),
                  for (final node in [
                    for (final c in clusters)
                      if (c.items.length == 1) c.items.single,
                  ])
                    Marker(
                      point: LatLng(node.latitude!, node.longitude!),
                      width: 110,
                      height: 84,
                      child: _NodeMarker(
                        node: node,
                        recent: _recentlyHeard(node),
                        stale: isStale(
                          advertTime(node.lastAdvert),
                          now,
                          staleAfter,
                        ),
                        badge: switch (latest[node.publicKey]) {
                          final sample? when view.reading != MapReading.none =>
                            telemetryBadge(
                              sample,
                              showBattery:
                                  view.reading != MapReading.temperature,
                              showTemperature:
                                  view.reading != MapReading.battery,
                              units: units,
                            ),
                          _ => null,
                        },
                        sharedId: sharedIds[node.publicKey.toLowerCase()],
                        onTap: () => _pick(node, radio),
                      ),
                    ),
                  if (radio != null)
                    Marker(
                      point: radio,
                      width: 40,
                      height: 40,
                      // Taps fall through to a cluster underneath.
                      child: Semantics(
                        label: context.l10n.yourRadio,
                        child: IgnorePointer(
                          child: Icon(
                            Icons.router,
                            color: scheme.primary,
                            size: 32,
                          ),
                        ),
                      ),
                    ),
                  if (_phone case final phone?)
                    Marker(
                      point: phone,
                      width: 24,
                      height: 24,
                      child: Semantics(
                        label: context.l10n.youLabel,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.blue,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (view.names && zoom != null && zoom >= markerNamesFromZoom)
                _MarkerNames(
                  nodes: [
                    for (final c in clusters)
                      if (c.items.length == 1) c.items.single,
                  ],
                ),
              const TakLayer(),
              HelpCallsLayer(radioKey: widget.radioKey),
              const RichAttributionWidget(
                attributions: [
                  TextSourceAttribution('OpenStreetMap contributors'),
                ],
              ),
            ],
          ),
          if (nodes.isEmpty && sorted.hiddenCount == 0 && radio == null)
            Center(
              child: Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(context.l10n.noPositionsYetNodesAppearHere),
                ),
              ),
            ),
          Positioned(
            left: 12,
            right: _toolbarRoom,
            top: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MapChips(),
                if (sorted.hiddenCount > 0 || nodes.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: (room.maxHeight - 72)
                          .clamp(48, 420)
                          .toDouble(),
                    ),
                    child: MapCountCard(nodes: sorted),
                  ),
              ],
            ),
          ),
          if (picked == null)
            Positioned(
              left: 12,
              bottom: zoomBottom,
              child: MapZoomButtons(onZoom: _zoomBy),
            ),
          if (picked != null)
            Positioned(
              left: 12,
              right: _toolbarRoom,
              bottom: 12,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 480,
                    maxHeight: (room.maxHeight * 0.6)
                        .clamp(120, 400)
                        .toDouble(),
                  ),
                  child: MapNodeCard(
                    key: ValueKey('map-card-${picked.publicKey}'),
                    node: picked,
                    from: radio,
                    reading: switch (latest[picked.publicKey]) {
                      final sample? => telemetryBadge(sample, units: units),
                      null => null,
                    },
                    onClose: () => setState(() => _picked = null),
                  ),
                ),
              ),
            ),
          // The card of a tapped node takes its place for a while.
          if (traffic.on && picked == null)
            Positioned(
              left: 12,
              right: _toolbarRoom,
              bottom: _trafficCardMargin,
              child: TrafficRouteCard(
                key: _trafficCardKey,
                onTap: () {
                  final latest = ref.read(trafficProvider).latest;
                  void openLog() => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PacketLogScreen(),
                    ),
                  );
                  if (latest == null) {
                    openLog();
                  } else {
                    showTrafficPacket(context, latest, onOpenLog: openLog);
                  }
                },
              ),
            ),
          Positioned(
            right: 12,
            top: 12,
            bottom: 12,
            child: Align(
              alignment: Alignment.topRight,
              child: _MapToolbar(
                locating: _locating,
                trafficOn: traffic.on,
                onLocate: _goToPhone,
                onAdvert: () => showAdvertChoice(context, ref),
                onFilter: () => showTrafficFilter(context, ref),
                onTraffic: () =>
                    ref.read(trafficProvider.notifier).setOn(!traffic.on),
                filtered: filtered,
                onNodes: () => showMapFilter(context, widget.radioKey),
                onSearch: () => _search(context, sorted),
                onFitAll: points.isEmpty ? null : () => _fitAll(points),
                options: _options(
                  context,
                  radio: radio,
                  favouritesOnly: favouritesOnly,
                  tracking: activeTrack != null,
                  rings: rings,
                  me: me,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeMarker extends ConsumerWidget {
  const _NodeMarker({
    required this.node,
    required this.onTap,
    this.recent = false,
    this.stale = false,
    this.badge,
    this.sharedId,
  });

  final NodeSummary node;
  final VoidCallback onTap;

  /// Whether it was heard lately; drawn with a green ring.
  final bool recent;

  /// Whether it hasn't been heard for the stale-after time; drawn faded,
  /// and said aloud.
  final bool stale;

  /// Latest readings, when there are recent ones.
  final String? badge;

  /// Its short ID, when another repeater or room has the same one.
  final String? sharedId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final look = ref
        .watch(nodeLooksProvider)
        .value?[node.publicKey.toLowerCase()];
    final color = switch (look) {
      NodeColour(:final colour) => colour,
      _ when node.isContact => scheme.primaryContainer,
      _ => scheme.surfaceContainerHighest,
    };
    final iconColour = switch (look) {
      NodeColour(:final colour) => onColour(colour),
      _ when node.isContact => scheme.onPrimaryContainer,
      _ => scheme.onSurfaceVariant,
    };
    final badgeText = badge;
    final tower = node.type == NodeType.repeater;
    final ring = recent
        ? mapRecentRing
        : node.isContact
        ? scheme.primary
        : scheme.outline;
    final staleText = stale
        ? context.l10n.staleBadge(
            timeAgo(node.lastAdvert, DateTime.now(), context.l10n),
          )
        : null;
    final idText = switch (sharedId) {
      final id? => context.l10n.gmapSharedId(id.toUpperCase()),
      null => null,
    };
    final spoken = [node.name, ?staleText, ?badgeText, ?idText].join(', ');
    // The circle stays centred on the node's position; the badge hangs
    // below it.
    final marker = Stack(
      alignment: Alignment.center,
      children: [
        Semantics(
          button: true,
          label: spoken,
          child: GestureDetector(
            // Bigger than the dot, so it's a comfortable target.
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color,
                  image: look is NodePhoto
                      ? DecorationImage(image: look.image, fit: BoxFit.cover)
                      : null,
                  shape: tower ? BoxShape.rectangle : BoxShape.circle,
                  borderRadius: tower ? BorderRadius.circular(12) : null,
                  border: Border.all(color: ring, width: recent ? 3 : 2),
                ),
                child: look is NodePhoto
                    ? null
                    : Icon(
                        switch (node.type) {
                          NodeType.chat => Icons.person,
                          NodeType.repeater => Icons.cell_tower,
                          _ => nodeIcon(node.type),
                        },
                        size: 20,
                        color: iconColour,
                      ),
              ),
            ),
          ),
        ),
        if (idText != null)
          Positioned(
            top: 0,
            child: ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: scheme.error),
                ),
                child: Text(
                  idText,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: scheme.onErrorContainer),
                ),
              ),
            ),
          ),
        if (badgeText != null)
          Positioned(
            bottom: 2,
            child: ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: scheme.outline),
                ),
                child: Text(
                  badgeText,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
          ),
      ],
    );
    // Faded, not recoloured: the spoken label carries the state too.
    return stale ? Opacity(opacity: 0.45, child: marker) : marker;
  }
}

/// An item in the map's Options menu.
class _MapOption {
  const _MapOption(this.key, this.icon, this.label, this.onTap);

  final String key;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// The map's tools in one frosted pill down the right side.
class _MapToolbar extends StatelessWidget {
  const _MapToolbar({
    required this.locating,
    required this.trafficOn,
    required this.onLocate,
    required this.onAdvert,
    required this.onFilter,
    required this.onTraffic,
    required this.filtered,
    required this.onNodes,
    required this.onSearch,
    required this.onFitAll,
    required this.options,
  });

  final bool locating;
  final bool trafficOn;
  final VoidCallback onLocate;
  final VoidCallback onAdvert;
  final VoidCallback onFilter;
  final VoidCallback onTraffic;

  /// Whether the person's filters could hide anyone.
  final bool filtered;
  final VoidCallback onNodes;
  final VoidCallback onSearch;
  final VoidCallback? onFitAll;
  final List<_MapOption> options;

  /// Whether every tool fits in [height] with its word under it. On a low
  /// screen the icons stay and the words go, so nothing is out of sight.
  bool _wordsFit(BuildContext context, double height) {
    final l10n = context.l10n;
    final style = Theme.of(context).textTheme.labelSmall;
    final scaler = MediaQuery.textScalerOf(context);
    var needed = 14.0;
    for (final word in [
      l10n.mapLocate,
      l10n.mapAdvert,
      if (trafficOn) l10n.uishMapPackets,
      l10n.mapTraffic,
      l10n.mapFilter,
      l10n.search,
      l10n.mapFitAll,
      l10n.mapOptions,
    ]) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout(maxWidth: 56);
      needed += math.max(48, painter.height + 32) + 2;
      painter.dispose();
    }
    return needed <= height;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, room) {
        final words = _wordsFit(context, room.maxHeight);
        return FrostedPanel(
          radius: 30,
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: SizedBox(
            width: 64,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // In a low window the tools scroll, with the options still there.
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ToolButton(
                          words: words,
                          key: const Key('map-locate'),
                          icon: Icons.near_me_outlined,
                          label: l10n.mapLocate,
                          tooltip: l10n.goToMyLocation,
                          busy: locating,
                          onTap: locating ? null : onLocate,
                        ),
                        _ToolButton(
                          words: words,
                          key: const Key('map-advert'),
                          icon: Icons.campaign_outlined,
                          label: l10n.mapAdvert,
                          tooltip: l10n.mapAdvert,
                          onTap: onAdvert,
                        ),
                        _ToolButton(
                          words: words,
                          key: const Key('map-traffic'),
                          icon: Icons.timeline,
                          label: l10n.mapTraffic,
                          tooltip: trafficOn
                              ? l10n.trafficHideLive
                              : l10n.trafficShowLive,
                          selected: trafficOn,
                          onTap: onTraffic,
                        ),
                        // Which packets are drawn only matters while they are.
                        if (trafficOn)
                          _ToolButton(
                            words: words,
                            key: const Key('map-filter'),
                            icon: Icons.podcasts,
                            label: l10n.uishMapPackets,
                            tooltip: l10n.trafficShowPackets,
                            onTap: onFilter,
                          ),
                        _ToolButton(
                          words: words,
                          key: const Key('map-nodes'),
                          icon: filtered
                              ? Icons.filter_alt
                              : Icons.filter_alt_outlined,
                          label: l10n.mapFilter,
                          tooltip: filtered
                              ? l10n.gmapFilterOn
                              : l10n.gmapFilterOpen,
                          selected: filtered,
                          onTap: onNodes,
                        ),
                        _ToolButton(
                          words: words,
                          key: const Key('map-search'),
                          icon: Icons.search,
                          label: l10n.search,
                          tooltip: l10n.mapSearchNodes,
                          onTap: onSearch,
                        ),
                        _ToolButton(
                          words: words,
                          key: const Key('map-fit-all'),
                          icon: Icons.open_in_full,
                          label: l10n.mapFitAll,
                          tooltip: l10n.mapShowAllNodes,
                          onTap: onFitAll,
                        ),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<_MapOption>(
                  key: const Key('map-options'),
                  tooltip: l10n.mapOptions,
                  onSelected: (o) => o.onTap(),
                  itemBuilder: (_) => [
                    for (final o in options)
                      PopupMenuItem(
                        key: Key(o.key),
                        value: o,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(o.icon),
                          title: Text(o.label),
                        ),
                      ),
                  ],
                  child: _ToolFace(
                    icon: Icons.more_horiz,
                    label: l10n.mapOptions,
                    words: words,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
    this.busy = false,
    this.words = true,
    super.key,
  });

  final bool words;

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onTap;
  final bool selected;
  final bool busy;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      toggled: selected ? true : null,
      enabled: onTap != null,
      label: tooltip,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: _ToolFace(
          icon: icon,
          label: label,
          selected: selected,
          busy: busy,
          enabled: onTap != null,
          words: words,
        ),
      ),
    ),
  );
}

class _ToolFace extends StatelessWidget {
  const _ToolFace({
    required this.icon,
    required this.label,
    this.selected = false,
    this.busy = false,
    this.enabled = true,
    this.words = true,
  });

  /// Whether the label stands under the icon. The tooltip says it either way.
  final bool words;

  final IconData icon;
  final String label;
  final bool selected;
  final bool busy;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colour = !enabled && !busy
        ? scheme.onSurface.withValues(alpha: 0.38)
        : selected
        ? scheme.primary
        : scheme.onSurface;
    return Container(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: selected
          ? BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(16),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (busy)
            const SizedBox.square(
              dimension: 22,
              child: Padding(
                padding: EdgeInsets.all(2),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            Icon(icon, size: 22, color: colour),
          if (words) ...[
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colour,
                fontWeight: selected ? FontWeight.w700 : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The names of [nodes] beside their markers. The markers already say them
/// aloud, and taps go through to what is underneath.
class _MarkerNames extends StatelessWidget {
  const _MarkerNames({required this.nodes});

  final List<NodeSummary> nodes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExcludeSemantics(
      child: IgnorePointer(
        child: MarkerLayer(
          markers: [
            for (final n in nodes)
              Marker(
                key: ValueKey('map-name-${n.publicKey}'),
                point: LatLng(n.latitude!, n.longitude!),
                width: 160,
                height: 24,
                // To the right of the point.
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(left: 26),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface.withValues(
                          alpha: 0.85,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          n.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A node in the search: one the filters hide, or one that is only
/// guessed at, says so.
typedef _Found = ({NodeSummary node, bool hidden, GuessedPlace? guess});

/// Finds a node on the map by name.
class _NodeSearchSheet extends StatefulWidget {
  const _NodeSearchSheet({required this.nodes});

  final MapNodes nodes;

  @override
  State<_NodeSearchSheet> createState() => _NodeSearchSheetState();
}

class _NodeSearchSheetState extends State<_NodeSearchSheet> {
  var _query = '';

  String _about(_Found found, AppLocalizations l10n) => [
    nodeKind(found.node.type, l10n),
    if (found.hidden) l10n.gmapHiddenByFilter,
    if (found.guess != null) l10n.gmapGuess,
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final all = <_Found>[
      for (final n in widget.nodes.shown) (node: n, hidden: false, guess: null),
      for (final n in widget.nodes.hidden) (node: n, hidden: true, guess: null),
      for (final g in widget.nodes.guesses)
        (node: g.node, hidden: false, guess: g.guess),
      for (final g in widget.nodes.hiddenGuesses)
        (node: g.node, hidden: true, guess: g.guess),
    ];
    final matches =
        [
          for (final n in all)
            if (q.isEmpty ||
                n.node.name.toLowerCase().contains(q) ||
                n.node.publicKey.toLowerCase().startsWith(q))
              n,
        ]..sort(
          (a, b) =>
              a.node.name.toLowerCase().compareTo(b.node.name.toLowerCase()),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const Key('map-search-field'),
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: context.l10n.mapSearchNodes,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? Center(child: Text(context.l10n.mapNoNodesMatch))
                  : ListView(
                      children: [
                        for (final n in matches)
                          ListTile(
                            leading: Icon(nodeIcon(n.node.type)),
                            title: Text(n.node.name),
                            subtitle: Text(_about(n, context.l10n)),
                            onTap: () => Navigator.pop(context, n),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Several nodes too close to tell apart at this zoom.
class _ClusterMarker extends StatelessWidget {
  const _ClusterMarker({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: context.l10n.mapClusterNodes(count),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF2F7DF6),
              shape: BoxShape.circle,
              border: Border.all(color: scheme.surface, width: 2.5),
              boxShadow: const [
                BoxShadow(color: Color(0x55000000), blurRadius: 6),
              ],
            ),
            child: Text(
              '$count',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
    );
  }
}
