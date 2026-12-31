import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/node_import.dart' show unprovenKeysProvider;
import '../app/path_walk.dart';
import '../app/typed_trace.dart';
import '../l10n/l10n.dart';
import 'map_tab.dart' show mapTilesProvider;
import 'path_map_screen.dart' show radioSpot;
import 'typed_trace_screen.dart';

/// IDs picked on the map, as they would be typed, and which way to go.
typedef PickedTrace = ({String ids, bool roundTrip});

/// Picks the repeaters for a trace by tapping them on a map. It only picks:
/// the trace is sent from [TypedTraceScreen].
class TracePickScreen extends ConsumerStatefulWidget {
  const TracePickScreen({this.picking = false, super.key});

  /// Whether to hand the picks back to the screen underneath, instead of
  /// opening [TypedTraceScreen] with them.
  final bool picking;

  @override
  ConsumerState<TracePickScreen> createState() => _TracePickScreenState();
}

class _TracePickScreenState extends ConsumerState<TracePickScreen> {
  final _picked = <WalkNode>[];

  void _done({required bool roundTrip, required int idBytes}) {
    final PickedTrace trace = (
      ids: [
        for (final n in _picked)
          n.publicKey.substring(0, idBytes * 2).toUpperCase(),
      ].join(', '),
      roundTrip: roundTrip,
    );
    if (widget.picking) {
      Navigator.of(context).pop(trace);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TypedTraceScreen(initial: trace.ids, roundTrip: trace.roundTrip),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final connection = ref.watch(connectionProvider);
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final discovered =
        ref.watch(discoveredProvider(radioKey)).value ?? const [];
    final unproven = ref.watch(unprovenKeysProvider(radioKey));
    final nodes = {
      for (final n in walkNodes(contacts, discovered, unproven: unproven))
        if (n.at != null) n.publicKey: n,
    }.values.toList();
    final idBytes = connection is Connected
        ? connection.radio.device.pathHashBytes ?? 1
        : 1;
    final me = radioSpot(connection);
    final places = [for (final n in nodes) n.at!, ?me];
    final fits = (_picked.length + 1) * idBytes <= maxTypedPathBytes;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.ttracePick),
        actions: [
          IconButton(
            tooltip: l10n.ttraceUndo,
            onPressed: _picked.isEmpty
                ? null
                : () => setState(_picked.removeLast),
            icon: const Icon(Icons.undo),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (nodes.isNotEmpty)
              Expanded(
                child: FlutterMap(
                  options: MapOptions(
                    initialCenter: places.first,
                    initialZoom: 11,
                    initialCameraFit: places.toSet().length < 2
                        ? null
                        : CameraFit.coordinates(
                            coordinates: places,
                            padding: const EdgeInsets.all(48),
                            maxZoom: 14,
                          ),
                  ),
                  children: [
                    ?ref.watch(mapTilesProvider),
                    PolylineLayer(
                      polylines: [
                        if (_picked.isNotEmpty)
                          Polyline(
                            points: <LatLng>[
                              ?me,
                              for (final n in _picked) n.at!,
                            ],
                            strokeWidth: 4,
                            color: scheme.primary,
                          ),
                      ],
                    ),
                    MarkerLayer(
                      markers: [
                        if (me != null)
                          Marker(
                            point: me,
                            width: 32,
                            height: 32,
                            child: Semantics(
                              label: l10n.yourRadio,
                              child: Icon(Icons.router, color: scheme.primary),
                            ),
                          ),
                        for (final n in nodes)
                          Marker(
                            point: n.at!,
                            width: 48,
                            height: 48,
                            child: _PickMarker(
                              name: n.unproven
                                  ? '${n.name}, ${l10n.nodeioMark}'
                                  : n.name,
                              unproven: n.unproven,
                              turn:
                                  _picked.lastIndexWhere(
                                    (p) => p.publicKey == n.publicKey,
                                  ) +
                                  1,
                              onTap:
                                  fits &&
                                      _picked.lastOrNull?.publicKey !=
                                          n.publicKey
                                  ? () => setState(() => _picked.add(n))
                                  : null,
                            ),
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
              ),
            // Never more than this, so the map keeps its room with large text.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.4,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      key: const ValueKey('trace-picked'),
                      nodes.isEmpty
                          ? l10n.ttraceNoPlaces
                          : _picked.isEmpty
                          ? l10n.ttracePickHelp
                          : [
                              for (final n in _picked)
                                n.unproven
                                    ? '${n.name} (${l10n.nodeioMark})'
                                    : n.name,
                            ].join(' → '),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          onPressed: _picked.isEmpty
                              ? null
                              : () => _done(roundTrip: true, idBytes: idBytes),
                          child: Text(l10n.ttraceThereAndBack),
                        ),
                        OutlinedButton(
                          onPressed: _picked.isEmpty
                              ? null
                              : () => _done(roundTrip: false, idBytes: idBytes),
                          child: Text(l10n.ttraceOneWay),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickMarker extends StatelessWidget {
  const _PickMarker({
    required this.name,
    required this.unproven,
    required this.turn,
    required this.onTap,
  });

  final String name;

  /// Whether it came from a file and nothing proves who it is.
  final bool unproven;

  /// Its place on the path, or 0 when it isn't picked.
  final int turn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: turn > 0,
      label: turn > 0 ? '$turn. $name' : name,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: CircleAvatar(
            radius: 16,
            backgroundColor: turn > 0 ? scheme.primary : scheme.surface,
            foregroundColor: turn > 0 ? scheme.onPrimary : scheme.onSurface,
            child: turn > 0
                ? Text('$turn')
                : Icon(
                    unproven ? Icons.gpp_maybe_outlined : Icons.cell_tower,
                    size: 18,
                  ),
          ),
        ),
      ),
    );
  }
}
