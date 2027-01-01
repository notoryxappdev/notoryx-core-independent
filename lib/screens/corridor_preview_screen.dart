import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/corridor.dart';
import '../app/node_import.dart' show unprovenKeysProvider;
import '../app/path_walk.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'map_tab.dart' show mapTilesProvider;
import 'path_map_screen.dart' show radioSpot;

/// Shows the circles the radio would put on a message to a place on the map.
/// The radio works them out by itself: nothing goes on the air.
class CorridorPreviewScreen extends ConsumerStatefulWidget {
  const CorridorPreviewScreen({this.to, super.key});

  /// Where the corridor should lead to start with.
  final LatLng? to;

  @override
  ConsumerState<CorridorPreviewScreen> createState() =>
      _CorridorPreviewScreenState();
}

class _CorridorPreviewScreenState extends ConsumerState<CorridorPreviewScreen> {
  late LatLng? _to = widget.to;
  bool _wide = false;
  bool _asking = false;
  bool _failed = false;
  AreaRoute? _route;

  /// Counts the questions, so a late answer to an old one is dropped.
  int _question = 0;

  Future<void> _ask() async {
    final connection = ref.read(connectionProvider);
    final to = _to;
    if (connection is! Connected || to == null) return;
    final question = ++_question;
    setState(() {
      _asking = true;
      _failed = false;
      _route = null;
    });
    AreaRoute? route;
    try {
      route = await connection.sync.planCorridor(
        latitude: to.latitude,
        longitude: to.longitude,
        wide: _wide,
      );
    } on ArgumentError {
      // A place that can't be written into the question.
    }
    if (!mounted || question != _question) return;
    setState(() {
      _asking = false;
      _route = route == null || route.circles.isEmpty ? null : route;
      _failed = _route == null;
    });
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
    final repeaters = {
      for (final n in walkNodes(contacts, discovered, unproven: unproven))
        if (n.at != null) n.publicKey: n,
    }.values.toList();
    final me = radioSpot(connection);
    final route = _route;
    final circles = route?.circles ?? const <AreaCircle>[];
    final inside = {
      for (final n in repeaters)
        if (insideCorridor(n.at!, circles)) n.publicKey,
    };
    final to = _to;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.corridorTitle)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              flex: 5,
              child: FlutterMap(
                options: MapOptions(
                  initialCenter:
                      me ?? repeaters.firstOrNull?.at ?? const LatLng(0, 0),
                  initialZoom: me == null && repeaters.isEmpty ? 1 : 9,
                  onTap: (_, place) {
                    setState(() => _to = place);
                    // A new place makes the old answer wrong.
                    _question++;
                    setState(() {
                      _route = null;
                      _asking = false;
                      _failed = false;
                    });
                  },
                ),
                children: [
                  ?ref.watch(mapTilesProvider),
                  CircleLayer(
                    circles: [
                      for (final c in circles)
                        if (!c.isUnlimited)
                          CircleMarker(
                            point: circleCentre(c),
                            radius: c.radiusKm * 1000,
                            useRadiusInMeter: true,
                            color: scheme.primary.withValues(alpha: 0.15),
                            borderColor: scheme.primary,
                            borderStrokeWidth: 2,
                          ),
                    ],
                  ),
                  PolylineLayer(
                    polylines: [
                      if (circles.isNotEmpty)
                        Polyline(
                          points: [?me, ...circles.map(circleCentre), ?to],
                          strokeWidth: 3,
                          color: scheme.primary,
                        ),
                    ],
                  ),
                  MarkerLayer(
                    markers: [
                      for (final n in repeaters)
                        Marker(
                          point: n.at!,
                          width: 32,
                          height: 32,
                          child: Semantics(
                            label: route == null
                                ? n.name
                                : inside.contains(n.publicKey)
                                ? l10n.corridorIn(n.name)
                                : l10n.corridorOut(n.name),
                            child: Icon(
                              route != null && !inside.contains(n.publicKey)
                                  ? Icons.cell_tower_outlined
                                  : Icons.cell_tower,
                              color:
                                  route != null && inside.contains(n.publicKey)
                                  ? scheme.primary
                                  : scheme.outline,
                            ),
                          ),
                        ),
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
                      if (to != null)
                        Marker(
                          point: to,
                          width: 40,
                          height: 40,
                          alignment: Alignment.topCenter,
                          child: Icon(
                            Icons.location_on,
                            size: 40,
                            color: scheme.error,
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
            Expanded(
              flex: 4,
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  _Line(Icons.visibility_outlined, l10n.corridorPreviewOnly),
                  if (me == null)
                    _Line(Icons.location_off_outlined, l10n.areaNeedsPosition),
                  if (to == null) _Line(Icons.touch_app, l10n.corridorPick),
                  SwitchListTile(
                    key: const ValueKey('corridor-wide'),
                    title: Text(l10n.corridorWide),
                    subtitle: Text(l10n.corridorWideDetail),
                    value: _wide,
                    onChanged: (on) {
                      setState(() => _wide = on);
                      if (_route != null || _asking) unawaited(_ask());
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: FilledButton(
                      key: const ValueKey('corridor-ask'),
                      onPressed:
                          connection is Connected &&
                              to != null &&
                              me != null &&
                              !_asking
                          ? _ask
                          : null,
                      child: Text(l10n.corridorAsk),
                    ),
                  ),
                  if (_asking)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: LinearProgressIndicator(),
                    ),
                  if (_failed) _Line(Icons.block, l10n.corridorFailed),
                  if (route != null) ...[
                    _Line(
                      route.followsRepeaters
                          ? Icons.cell_tower
                          : Icons.straighten,
                      route.followsRepeaters
                          ? l10n.corridorFollows
                          : l10n.corridorStraight,
                    ),
                    _Line(
                      Icons.radar,
                      l10n.corridorCount(
                        inside.length,
                        repeaters.length - inside.length,
                      ),
                    ),
                    if (route.isThin)
                      _Line(Icons.warning_amber_rounded, l10n.corridorThin),
                    if (route.isBeyondRepeaters)
                      _Line(Icons.warning_amber_rounded, l10n.corridorBeyond),
                    if (circles.any((c) => c.isUnlimited))
                      _Line(
                        Icons.warning_amber_rounded,
                        l10n.corridorUnlimited,
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
