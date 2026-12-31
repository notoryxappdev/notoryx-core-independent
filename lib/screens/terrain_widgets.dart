/// The pieces the two terrain tools share: a map beside its panel, the
/// buttons on the map, and how problems and guesses are put into words.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/elevation.dart';
import '../app/range_rings.dart';
import '../app/terrain_store.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import 'map_tab.dart' show mapTilesProvider;

/// Good signal, or a clear path. The colours the coverage maps use.
const terrainGoodColour = Color(0xFF009E73);

/// Little to spare.
const terrainWeakColour = Color(0xFFE69F00);

/// The unit the app shows distances in on this phone.
DistanceUnit get terrainUnit =>
    distanceUnitFor(WidgetsBinding.instance.platformDispatcher.locale);

/// "915" or "910.525".
String mhzText(double mhz) =>
    mhz.toStringAsFixed(mhz == mhz.roundToDouble() ? 0 : 3);

/// What to say about a [problem] fetching ground heights.
String elevationProblemText(AppLocalizations l10n, ElevationProblem problem) =>
    switch (problem) {
      ElevationProblem.offline => l10n.terrainFailed,
      ElevationProblem.busy => l10n.terrainServiceBusy,
      _ => l10n.terrainBadReply,
    };

/// A [map] with a [panel] of controls: under it on a phone, beside it where
/// there's the width. Needs a height to fill, so not for inside a list.
class TerrainPanes extends StatelessWidget {
  const TerrainPanes({super.key, required this.map, required this.panel});

  final Widget map;
  final List<Widget> panel;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final beside =
          room.maxWidth >= wideLayout ||
          (room.maxWidth > room.maxHeight && room.maxHeight < 500);
      final controls = Material(
        type: MaterialType.transparency,
        child: ListView(
          key: const ValueKey('terrain-panel'),
          padding: EdgeInsets.fromLTRB(
            Gap.lg,
            Gap.md,
            Gap.lg,
            MediaQuery.paddingOf(context).bottom + Gap.xl,
          ),
          children: panel,
        ),
      );
      return Flex(
        direction: beside ? Axis.horizontal : Axis.vertical,
        children: [
          Expanded(flex: beside ? 3 : 5, child: map),
          Expanded(flex: beside ? 2 : 6, child: controls),
        ],
      );
    },
  );
}

/// The map both tools draw on: the app's tiles, a way to dim them, and
/// buttons to zoom and to come back to what matters.
class TerrainMap extends ConsumerStatefulWidget {
  const TerrainMap({
    super.key,
    required this.controller,
    required this.focus,
    required this.layers,
    required this.onPlace,
    this.banner,
  });

  final MapController controller;

  /// What the map shows first, and comes back to.
  final List<LatLng> focus;
  final List<Widget> layers;

  /// Told where the map was held, or right clicked with a mouse.
  final void Function(LatLng at) onPlace;

  /// Shown over the top of the map.
  final Widget? banner;

  @override
  ConsumerState<TerrainMap> createState() => _TerrainMapState();
}

class _TerrainMapState extends ConsumerState<TerrainMap> {
  bool? _dim;

  void _zoom(double by) {
    final camera = widget.controller.camera;
    widget.controller.move(camera.center, (camera.zoom + by).clamp(1.0, 19.0));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tiles = ref.watch(mapTilesProvider);
    final dim = _dim ?? Theme.of(context).brightness == Brightness.dark;
    final fit = terrainFit(widget.focus);
    return Stack(
      children: [
        FlutterMap(
          mapController: widget.controller,
          options: MapOptions(
            initialCenter: widget.focus.firstOrNull ?? const LatLng(20, 0),
            initialZoom: widget.focus.isEmpty ? 2 : 12,
            initialCameraFit: fit,
            onLongPress: (_, at) => widget.onPlace(at),
            onSecondaryTap: (_, at) => widget.onPlace(at),
          ),
          children: [
            ?tiles,
            if (dim)
              const IgnorePointer(
                child: ColoredBox(
                  color: Color(0x80000000),
                  child: SizedBox.expand(),
                ),
              ),
            ...widget.layers,
            const RichAttributionWidget(
              alignment: AttributionAlignment.bottomLeft,
              attributions: [
                TextSourceAttribution('OpenStreetMap contributors'),
                TextSourceAttribution('Open-Meteo, Copernicus DEM'),
              ],
            ),
          ],
        ),
        if (widget.banner case final banner?)
          PositionedDirectional(top: 8, start: 8, end: 64, child: banner),
        PositionedDirectional(
          top: 8,
          bottom: 8,
          end: 8,
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              child: Material(
                elevation: 2,
                borderRadius: BorderRadius.circular(24),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: l10n.terrainZoomIn,
                      icon: const Icon(Icons.add),
                      onPressed: () => _zoom(1),
                    ),
                    IconButton(
                      tooltip: l10n.terrainZoomOut,
                      icon: const Icon(Icons.remove),
                      onPressed: () => _zoom(-1),
                    ),
                    IconButton(
                      tooltip: l10n.terrainCentre,
                      icon: const Icon(Icons.center_focus_strong_outlined),
                      onPressed: widget.focus.isEmpty
                          ? null
                          : () => showOnMap(widget.controller, widget.focus),
                    ),
                    IconButton(
                      tooltip: dim ? l10n.terrainBrighten : l10n.terrainDim,
                      isSelected: dim,
                      icon: const Icon(Icons.brightness_6_outlined),
                      onPressed: () => setState(() => _dim = !dim),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A camera that shows all of [points], or null when one place is all
/// there is.
CameraFit? terrainFit(List<LatLng> points) => points.length < 2
    ? null
    : CameraFit.coordinates(
        coordinates: points,
        // Clear of the banner on top and the buttons down the side.
        padding: const EdgeInsets.fromLTRB(32, 96, 64, 32),
        maxZoom: 15,
      );

/// Moves the map so that all of [points] can be seen.
void showOnMap(MapController map, List<LatLng> points) {
  final fit = terrainFit(points);
  if (fit != null) {
    map.fitCamera(fit);
  } else if (points.isNotEmpty) {
    map.move(points.single, math.max(map.camera.zoom, 12));
  }
}

/// What went wrong, plainly, and a way to try again.
class TerrainProblemCard extends StatelessWidget {
  const TerrainProblemCard({
    super.key,
    required this.problem,
    required this.onRetry,
  });

  final ElevationProblem problem;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Gap.sm,
            children: [
              Icon(Icons.cloud_off_outlined, color: scheme.error),
              Expanded(
                child: Text(elevationProblemText(context.l10n, problem)),
              ),
            ],
          ),
          const SizedBox(height: Gap.sm),
          FilledButton.icon(
            key: const ValueKey('terrain-retry'),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(context.l10n.terrainTryAgain),
          ),
        ],
      ),
    );
  }
}

/// Says that all this is an estimate, and of what.
class TerrainEstimateNote extends StatelessWidget {
  const TerrainEstimateNote({super.key});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Gap.sm,
    children: [
      const Icon(Icons.park_outlined, size: 20),
      Expanded(child: Text(context.l10n.terrainEstimateNote)),
    ],
  );
}

/// Picks how much the air bends radio waves, with what that means.
class AirBendPicker extends ConsumerWidget {
  const AirBendPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final choices = ref.watch(terrainChoicesProvider);
    return ExpansionTile(
      key: const ValueKey('terrain-air'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: Gap.md),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      title: Text(l10n.terrainAirTitle),
      subtitle: Text(_name(l10n, choices.air)),
      children: [
        Text(l10n.terrainAirNote),
        const SizedBox(height: Gap.sm),
        Wrap(
          spacing: Gap.sm,
          children: [
            for (final air in AirBend.values)
              ChoiceChip(
                key: ValueKey('terrain-air-${air.name}'),
                label: Text(_name(l10n, air)),
                selected: choices.air == air,
                onSelected: (_) => ref
                    .read(terrainChoicesProvider.notifier)
                    .use(choices.copyWith(air: air)),
              ),
          ],
        ),
      ],
    );
  }

  static String _name(AppLocalizations l10n, AirBend air) => switch (air) {
    AirBend.none => l10n.terrainAirNone,
    AirBend.usual => l10n.terrainAirUsual,
    AirBend.strong => l10n.terrainAirStrong,
  };
}
