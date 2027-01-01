import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/units.dart';
import '../app/range_rings.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/signal_scale.dart';
import '../app/time_ago.dart';
import '../app/wardrive.dart';
import '../l10n/l10n.dart';
import 'map_tab.dart' show mapTilesProvider;

/// The colour for a link of [best] dB.
Color wardriveColor(double? best) => best == null
    ? const Color(0xFF9E9E9E)
    : switch (SignalGrade.of(best)) {
        SignalGrade.good => const Color(0xFF009E73),
        SignalGrade.fair => const Color(0xFFE69F00),
        SignalGrade.poor => const Color(0xFFD55E00),
      };

/// The colour for what was found in a square.
Color squareColor(SquareResult result) => switch (result) {
  SquareResult.bothWays => const Color(0xFF009E73),
  SquareResult.repeaterOnly => const Color(0xFF00A8B2),
  SquareResult.passive => const Color(0xFF0D66E1),
  SquareResult.noAnswer => const Color(0xFFD32F2F),
  SquareResult.skipped => const Color(0xFFE69F00),
};

String squareResultLabel(AppLocalizations l10n, SquareResult result) =>
    switch (result) {
      SquareResult.bothWays => l10n.wdBothWays,
      SquareResult.repeaterOnly => l10n.wdRepeaterOnly,
      SquareResult.passive => l10n.wdPassive,
      SquareResult.noAnswer => l10n.wdNoAnswer,
      SquareResult.skipped => l10n.wdSkipped,
    };

/// A drive, or several, as coloured squares. Tapping one tells what was
/// recorded there.
class WardriveMap extends ConsumerStatefulWidget {
  const WardriveMap({
    required this.records,
    required this.square,
    required this.live,
    this.repeater,
    super.key,
  });

  /// Oldest first; at least one.
  final List<WardriveRecord> records;

  /// The size of the squares in metres.
  final int square;

  /// Whether points are still coming in, so the map can follow them.
  final bool live;

  /// The one repeater to show, or null for all.
  final String? repeater;

  @override
  ConsumerState<WardriveMap> createState() => _WardriveMapState();
}

class _WardriveMapState extends ConsumerState<WardriveMap> {
  final _map = MapController();
  final LayerHitNotifier<SquareSummary> _hit = ValueNotifier(null);
  late bool _follow = widget.live;
  bool _ready = false;

  /// The square tapped last, joined by lines to the repeaters heard there.
  MapSquare? _picked;

  LatLng get _last => widget.records.last.place;

  @override
  void didUpdateWidget(WardriveMap old) {
    super.didUpdateWidget(old);
    if (_ready && _follow && widget.live && old.records.last.place != _last) {
      _map.move(_last, _map.camera.zoom);
    }
  }

  @override
  void dispose() {
    _map.dispose();
    _hit.dispose();
    super.dispose();
  }

  void _recentre() {
    final places = [for (final r in widget.records) r.place];
    if (places.toSet().length == 1) {
      _map.move(places.first, 15);
      return;
    }
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: places,
        padding: const EdgeInsets.all(32),
        maxZoom: 16,
      ),
    );
  }

  void _open(SquareSummary square) {
    setState(() => _picked = square.square);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _SquareSheet(square: square, repeater: widget.repeater),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final squares = squaresOf(
      widget.records,
      widget.square,
      repeater: widget.repeater,
    );
    final known = ref.watch(knownRepeatersProvider);
    final one = widget.repeater;
    final place = one == null ? null : knownRepeater(known, one)?.place;
    final lines = <Polyline>[];
    final towers = {?place};
    for (final s in squares) {
      final ends = [
        if (place != null && s.repeaters.isNotEmpty)
          place
        else if (s.square == _picked)
          for (final id in s.repeaters.keys) ?knownRepeater(known, id)?.place,
      ];
      for (final end in ends) {
        towers.add(end);
        lines.add(
          Polyline(
            points: [_middle(s.square), end],
            color: _edge(s).withValues(alpha: s.square == _picked ? 0.9 : 0.4),
            strokeWidth: s.square == _picked ? 2.5 : 1.5,
          ),
        );
      }
    }
    final several = {for (final r in widget.records) r.place}.length > 1;
    return SizedBox(
      height: 360,
      child: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: _last,
              initialZoom: 15,
              initialCameraFit: several && !widget.live
                  ? CameraFit.coordinates(
                      coordinates: [for (final r in widget.records) r.place],
                      padding: const EdgeInsets.all(32),
                      maxZoom: 16,
                    )
                  : null,
              onMapReady: () => _ready = true,
              onPositionChanged: (_, byHand) {
                if (byHand && _follow) setState(() => _follow = false);
              },
            ),
            children: [
              ?ref.watch(mapTilesProvider),
              GestureDetector(
                onTap: () {
                  final hit = _hit.value?.hitValues.firstOrNull;
                  if (hit != null) _open(hit);
                },
                child: PolygonLayer<SquareSummary>(
                  hitNotifier: _hit,
                  polygons: [
                    for (final s in squares)
                      Polygon(
                        points: squareCorners(s.square),
                        hitValue: s,
                        color: _fill(s),
                        borderColor: _edge(s),
                        borderStrokeWidth: s.result == SquareResult.skipped
                            ? 2
                            : 1,
                      ),
                  ],
                ),
              ),
              PolylineLayer(polylines: lines),
              MarkerLayer(
                markers: [
                  for (final at in towers)
                    Marker(
                      point: at,
                      child: const Icon(Icons.cell_tower, color: Colors.black),
                    ),
                ],
              ),
              CircleLayer(
                circles: [
                  if (widget.live)
                    CircleMarker(
                      point: _last,
                      radius: 7,
                      color: Theme.of(context).colorScheme.primary,
                      borderColor: Colors.white,
                      borderStrokeWidth: 2,
                    ),
                ],
              ),
              const RichAttributionWidget(
                attributions: [
                  TextSourceAttribution('OpenStreetMap contributors'),
                ],
              ),
            ],
          ),
          PositionedDirectional(
            top: 8,
            end: 8,
            child: Column(
              children: [
                IconButton.filledTonal(
                  tooltip: l10n.wdRecentre,
                  icon: const Icon(Icons.center_focus_strong),
                  onPressed: _recentre,
                ),
                if (widget.live)
                  IconButton.filledTonal(
                    tooltip: l10n.wdFollow,
                    isSelected: _follow,
                    icon: const Icon(Icons.navigation_outlined),
                    selectedIcon: const Icon(Icons.navigation),
                    onPressed: () {
                      setState(() => _follow = !_follow);
                      if (_follow) _map.move(_last, _map.camera.zoom);
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _edge(SquareSummary s) =>
      widget.repeater == null ? squareColor(s.result) : wardriveColor(s.best);

  Color _fill(SquareSummary s) =>
      _edge(s).withValues(alpha: s.result == SquareResult.skipped ? 0 : 0.4);
}

LatLng _middle(MapSquare s) {
  final corners = squareCorners(s);
  return LatLng(
    (corners[0].latitude + corners[2].latitude) / 2,
    (corners[0].longitude + corners[2].longitude) / 2,
  );
}

/// What was recorded in one square.
class _SquareSheet extends ConsumerWidget {
  const _SquareSheet({required this.square, this.repeater});

  final SquareSummary square;
  final String? repeater;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final known = ref.watch(knownRepeatersProvider);
    final unit = ref.watch(distanceUnitProvider);
    const distance = Distance(roundResult: false);
    final middle = _middle(square.square);
    final found = square.repeaters.entries.toList()
      ..sort((a, b) => (b.value ?? -99).compareTo(a.value ?? -99));
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: Icon(
              square.result == SquareResult.skipped
                  ? Icons.crop_square
                  : Icons.square,
              color: repeater == null
                  ? squareColor(square.result)
                  : wardriveColor(square.best),
            ),
            title: Text(squareResultLabel(l10n, square.result)),
            subtitle: Text(
              [
                l10n.wdSquareCounts(
                  square.answered,
                  square.unanswered,
                  square.passive,
                  square.skipped,
                ),
                l10n.wdLastAt(
                  timeAgo(
                    square.lastAt ~/ 1000,
                    ref.read(safetyClockProvider)(),
                    l10n,
                  ),
                ),
              ].join('\n'),
            ),
          ),
          for (final MapEntry(key: id, value: link) in found)
            ListTile(
              leading: const Icon(Icons.cell_tower),
              title: Text(repeaterLabel(known, id)),
              subtitle: Text(
                [
                  link == null ? l10n.wdLinkUnknown : l10n.wdLink(_db(link)),
                  if (knownRepeater(known, id)?.place case final place?)
                    ringLabel(distance(middle, place), unit),
                ].join(' · '),
              ),
            ),
        ],
      ),
    );
  }
}

String _db(double value) => value.toStringAsFixed(1);
