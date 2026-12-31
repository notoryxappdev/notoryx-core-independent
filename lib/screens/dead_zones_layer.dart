import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/trip.dart';
import '../l10n/l10n.dart';

/// The places marked in the trip log as having no coverage, for any map.
/// Each is a crossed out signal mark; tapping one shows the note and when it
/// was made. Draws nothing when there are none.
class DeadZonesLayer extends ConsumerWidget {
  const DeadZonesLayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zones = ref.watch(tripDeadZonesProvider);
    if (zones.isEmpty) return const SizedBox.shrink();
    return MarkerLayer(
      markers: [
        for (final (i, zone) in zones.indexed)
          Marker(
            key: ValueKey('dead-zone-$i'),
            point: zone.position,
            width: 48,
            height: 48,
            child: _Mark(zone: zone),
          ),
      ],
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark({required this.zone});

  final TripDeadZone zone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Semantics(
      button: true,
      label: l10n.tripLogDeadZone,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (_) => _Summary(zone: zone),
        ),
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              shape: BoxShape.circle,
              border: Border.all(color: scheme.error, width: 2),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.signal_cellular_off,
                size: 20,
                color: scheme.onErrorContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.zone});

  final TripDeadZone zone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final material = MaterialLocalizations.of(context);
    final at = zone.at.toLocal();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.tripLogDeadZone,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (zone.text.isNotEmpty) Text(zone.text),
            const SizedBox(height: 8),
            Text(
              '${material.formatMediumDate(at)} '
              '${material.formatTimeOfDay(TimeOfDay.fromDateTime(at))}',
              style: theme.textTheme.bodySmall,
            ),
            Text(
              '${zone.position.latitude.toStringAsFixed(5)}, '
              '${zone.position.longitude.toStringAsFixed(5)}',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
