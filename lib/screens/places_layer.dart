import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/distance_text.dart';
import '../app/places.dart';
import '../l10n/l10n.dart';
import 'coordinates_view.dart';

/// The saved waypoints as pins and the saved routes as dashed lines, for
/// any map. Draws nothing while the layer is turned off. Tapping a pin
/// calls [onWaypoint], or shows the waypoint's name, coordinates and note.
class PlacesLayer extends ConsumerWidget {
  const PlacesLayer({this.onWaypoint, super.key});

  /// Called with the waypoint whose pin was tapped.
  final void Function(Waypoint waypoint)? onWaypoint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(placesLayerProvider).value ?? true;
    final places = ref.watch(placesProvider).value ?? const Places();
    if (!on || places.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        if (places.routes.isNotEmpty)
          PolylineLayer(
            polylines: [
              for (final route in places.routes)
                Polyline(
                  points: [for (final p in route.points) p.at],
                  strokeWidth: 3,
                  color: scheme.tertiary,
                  pattern: StrokePattern.dashed(segments: const [10, 8]),
                ),
            ],
          ),
        if (places.waypoints.isNotEmpty)
          MarkerLayer(
            markers: [
              for (final waypoint in places.waypoints)
                Marker(
                  key: ValueKey('place-pin-${waypoint.id}'),
                  point: waypoint.at,
                  width: 48,
                  height: 48,
                  // The pin's tip, not its middle, is on the place.
                  alignment: Alignment.topCenter,
                  child: _Pin(
                    waypoint: waypoint,
                    onTap: () => (onWaypoint ?? _show(context))(waypoint),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  void Function(Waypoint) _show(BuildContext context) =>
      (waypoint) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => WaypointSummary(waypoint: waypoint),
      );
}

class _Pin extends StatelessWidget {
  const _Pin({required this.waypoint, required this.onTap});

  final Waypoint waypoint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: waypoint.name,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Icon(
            Icons.place,
            size: 36,
            color: scheme.tertiary,
            shadows: const [Shadow(color: Color(0x88000000), blurRadius: 4)],
          ),
        ),
      ),
    );
  }
}

/// A waypoint's name, coordinates, height and note, as shown when its pin
/// is tapped.
class WaypointSummary extends ConsumerWidget {
  const WaypointSummary({required this.waypoint, super.key});

  final Waypoint waypoint;

  @override
  Widget build(BuildContext context, WidgetRef ref) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              waypoint.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: 8),
          PositionLine(waypoint.at, selectable: true),
          if (waypoint.elevation case final metres?)
            Text(
              '${context.l10n.placesElevation}: '
              '${shownAccuracy(metres, ref.watch(distanceUnitProvider))}',
            ),
          if (waypoint.note.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(waypoint.note),
          ],
        ],
      ),
    ),
  );
}
