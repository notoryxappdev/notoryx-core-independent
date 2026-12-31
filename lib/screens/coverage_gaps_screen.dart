import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/coverage_gaps.dart';
import '../app/coverage_sharing.dart' show coverageCellShapeProvider;
import '../l10n/l10n.dart';
import 'coverage_map.dart';

Color _gapColor(GapLevel level) => switch (level) {
  GapLevel.unsure => coverageUnknown,
  GapLevel.good => coverageGood,
  GapLevel.patchy => coverageFair,
  GapLevel.bad => coverageBad,
};

/// Where the person's own messages got through and where they failed, with
/// the worst places listed.
class CoverageGapsScreen extends ConsumerStatefulWidget {
  const CoverageGapsScreen({super.key});

  @override
  ConsumerState<CoverageGapsScreen> createState() => _CoverageGapsScreenState();
}

class _CoverageGapsScreenState extends ConsumerState<CoverageGapsScreen> {
  final _map = MapController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _map.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _show(LatLng at) {
    _map.move(at, 13);
    // The list can be below the map, so bring the map back into view.
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _clear() async {
    final l10n = context.l10n;
    final sure = await askCoverage(
      context,
      title: l10n.gapClear,
      body: l10n.gapClearConfirm,
      yes: l10n.clear,
    );
    if (sure) await clearCoverageGaps(ref.read(storeProvider));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final shapeOf = ref.watch(coverageCellShapeProvider);
    final cells = ref.watch(coverageGapsProvider).value ?? const <GapCell>[];
    final shapes = {for (final c in cells) c.cell: ?shapeOf(c.cell)};
    final worst = worstGaps(cells);
    final first = [
      for (final c in worst) ?shapes[c.cell],
      ...shapes.values,
    ].firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.gapTitle),
        actions: [
          IconButton(
            tooltip: l10n.gapClear,
            icon: const Icon(Icons.delete_outline),
            onPressed: cells.isEmpty ? null : () => unawaited(_clear()),
          ),
        ],
      ),
      body: ListView(
        controller: _scroll,
        children: [
          if (first != null) ...[
            CoverageMap(
              controller: _map,
              fit: [first.centre],
              children: [
                PolygonLayer(
                  polygons: [
                    for (final c in cells)
                      if (shapes[c.cell] case final shape?)
                        Polygon(
                          points: shape.corners,
                          color: _gapColor(c.level).withValues(alpha: 0.35),
                          borderColor: _gapColor(c.level),
                          borderStrokeWidth: 1,
                        ),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l10n.gapLegend,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.gapIntro),
          ),
          if (cells.isEmpty)
            ListTile(title: Text(l10n.gapEmpty))
          else ...[
            ListTile(
              title: Text(
                l10n.gapWorst,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (worst.isEmpty) ListTile(title: Text(l10n.gapNoWorst)),
            for (final c in worst)
              _WorstTile(cell: c, at: shapes[c.cell]?.centre, onShow: _show),
          ],
        ],
      ),
    );
  }
}

/// One of the worst places: how many failed, and where. A tap shows it on
/// the map.
class _WorstTile extends StatelessWidget {
  const _WorstTile({
    required this.cell,
    required this.at,
    required this.onShow,
  });

  final GapCell cell;
  final LatLng? at;
  final ValueChanged<LatLng> onShow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final at = this.at;
    return ListTile(
      key: ValueKey('gap-${cell.cell}'),
      leading: Icon(Icons.hexagon, color: _gapColor(cell.level)),
      title: Text(l10n.gapCellFailed(cell.failed, cell.sends)),
      subtitle: at == null
          ? null
          : Text(
              '${at.latitude.toStringAsFixed(4)}, '
              '${at.longitude.toStringAsFixed(4)}',
            ),
      trailing: at == null
          ? null
          : Icon(Icons.my_location, semanticLabel: l10n.gapShowOnMap),
      onTap: at == null ? null : () => onShow(at),
    );
  }
}
