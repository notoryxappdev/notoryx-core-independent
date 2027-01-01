import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/units.dart';
import '../app/connection.dart';
import '../app/elevation.dart';
import '../app/line_of_sight.dart';
import '../app/range_rings.dart';
import '../app/telemetry.dart';
import '../app/terrain_profile.dart';
import '../app/terrain_store.dart';
import '../app/terrain_survey.dart' show radioBudgetProvider;
import '../app/text_folding.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/notice.dart';
import 'terrain_profile_screen.dart';
import 'terrain_widgets.dart';

/// Checks the ground between any two points: your radio, contacts, saved
/// places and points added on this map.
class LineOfSightScreen extends ConsumerStatefulWidget {
  const LineOfSightScreen({super.key});

  @override
  ConsumerState<LineOfSightScreen> createState() => _LineOfSightScreenState();
}

class _LineOfSightScreenState extends ConsumerState<LineOfSightScreen> {
  final _map = MapController();

  /// Whether points other than the two ends are drawn.
  bool _others = true;

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  Future<void> _add(LatLng at) async {
    final l10n = context.l10n;
    final id = await ref
        .read(addedPointsProvider.notifier)
        .add(at, l10n.losPointName);
    if (id == null && mounted) showNotice(context, l10n.losPointsFull);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final check = ref.watch(losCheckProvider);
    final (:a, :b) = ref.watch(losEndsProvider);
    final points = ref.watch(losPointsProvider);
    final choices = ref.watch(terrainChoicesProvider);
    final mhz = ref.watch(radioBudgetProvider)?.mhz;
    final controller = ref.read(losCheckProvider.notifier);
    ref.listen(losCheckProvider.select((c) => c.ground), (_, ground) {
      if (ground != null) showOnMap(_map, [ground.a.at, ground.b.at]);
    });
    // Findings for other ends, or for where one was before, aren't shown.
    final ground = ref.watch(losGroundProvider);
    final path = ground == null
        ? null
        : losProfile(
            ground,
            heightA: choices.losHeightA,
            heightB: choices.losHeightB,
            mhz: mhz ?? defaultFresnelMhz,
            earthFactor: choices.air.factor,
          );
    final line = ground == null
        ? const <LatLng>[]
        : losPath(ground.a.at, ground.b.at);
    final distance = a == null || b == null ? null : losDistance(a.at, b.at);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.lineOfSight)),
      body: TerrainPanes(
        map: TerrainMap(
          controller: _map,
          focus: [?a?.at, ?b?.at],
          onPlace: _add,
          banner: a == null || b == null
              ? null
              : _Banner(a: a, b: b, path: path),
          layers: [
            if (a != null && b != null)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: line.isEmpty ? [a.at, b.at] : line,
                    strokeWidth: 3,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ],
              ),
            if (path != null)
              CircleLayer(
                circles: [
                  for (final s in path.blockedStretches)
                    CircleMarker(
                      point: line[s.worst],
                      radius: 9,
                      color: Colors.transparent,
                      borderColor: Theme.of(context).colorScheme.error,
                      borderStrokeWidth: 3,
                    ),
                ],
              ),
            MarkerLayer(
              markers: [
                // The two ends last, so they're on top.
                for (final p in [
                  if (_others)
                    for (final p in points)
                      if (p.id != a?.id && p.id != b?.id) p,
                  ?b,
                  ?a,
                ])
                  Marker(
                    point: p.at,
                    width: 48,
                    height: 48,
                    child: _PointPin(
                      point: p,
                      end: p.id == a?.id
                          ? 'A'
                          : p.id == b?.id
                          ? 'B'
                          : null,
                      onTap: () => controller.tap(p.id),
                    ),
                  ),
              ],
            ),
          ],
        ),
        panel: [
          Text(l10n.losIntro),
          const SizedBox(height: Gap.sm),
          _EndRow(letter: 'A', point: a, first: true),
          _EndRow(letter: 'B', point: b, first: false),
          const SizedBox(height: Gap.sm),
          if (distance == LosDistance.tooClose)
            Text(l10n.losTooClose)
          else if (distance == LosDistance.tooFar)
            Text(
              l10n.losTooFar(
                ringLabel(losLongest, ref.watch(distanceUnitProvider)),
              ),
            )
          else if (check.problem case final ElevationProblem problem)
            TerrainProblemCard(problem: problem, onRetry: controller.check)
          else if (check.busy)
            _Checking(onCancel: controller.cancel)
          else if (path == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                key: const ValueKey('los-check'),
                onPressed: distance == null ? null : controller.check,
                icon: const Icon(Icons.terrain),
                label: Text(l10n.losCheck),
              ),
            )
          else
            _Findings(
              path: path,
              a: ground!.a,
              onShow: (at) => _map.move(line[at], 14),
            ),
          const SizedBox(height: Gap.md),
          _HeightSlider(point: a, letter: 'A', first: true),
          _HeightSlider(point: b, letter: 'B', first: false),
          Text(
            mhz == null
                ? l10n.losFrequencyGuess(mhzText(defaultFresnelMhz))
                : l10n.losFrequency(mhzText(mhz)),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Gap.sm),
          const TerrainEstimateNote(),
          const AirBendPicker(),
          SwitchListTile(
            key: const ValueKey('los-others'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.losShowOthers),
            value: _others,
            onChanged: (on) => setState(() => _others = on),
          ),
          _AddedPoints(onAdd: () => _add(_map.camera.center)),
        ],
      ),
    );
  }
}

/// The status in a word, with an icon and a colour.
(IconData, Color, String) _statusFace(BuildContext context, LosStatus? status) {
  final l10n = context.l10n;
  final scheme = Theme.of(context).colorScheme;
  return switch (status) {
    LosStatus.clear => (Icons.check_circle, terrainGoodColour, l10n.losClear),
    LosStatus.marginal => (
      Icons.warning_amber_rounded,
      scheme.tertiary,
      l10n.losMarginal,
    ),
    LosStatus.blocked => (Icons.block, scheme.error, l10n.losBlocked),
    LosStatus.unknown => (
      Icons.help_outline,
      scheme.onSurfaceVariant,
      l10n.losUnknown,
    ),
    null => (
      Icons.radio_button_unchecked,
      scheme.onSurfaceVariant,
      l10n.losNotChecked,
    ),
  };
}

/// Who to who, how it went, how far, and their latest readings.
class _Banner extends ConsumerWidget {
  const _Banner({required this.a, required this.b, required this.path});

  final LosPoint a;
  final LosPoint b;
  final PathProfile? path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context).textTheme;
    final (icon, colour, status) = _statusFace(
      context,
      path == null ? null : losStatus(path!),
    );
    final latest =
        ref
            .watch(latestTelemetryProvider(ref.watch(radioKeyProvider) ?? ''))
            .value ??
        const {};
    final readings = [
      for (final p in [a, b])
        if (latest[p.id] case final sample?)
          if (telemetryBadge(sample, units: ref.watch(unitsProvider))
              case final badge?)
            '${losPointName(l10n, p)}: $badge',
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Gap.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.losPair(losPointName(l10n, a), losPointName(l10n, b)),
              style: theme.titleSmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Row(
              spacing: Gap.xs,
              children: [
                Icon(icon, size: 18, color: colour),
                Flexible(
                  child: Text(
                    '$status · '
                    '${ringLabel(metresBetween(a.at, b.at), ref.watch(distanceUnitProvider))}',
                    key: const ValueKey('los-status'),
                  ),
                ),
              ],
            ),
            for (final line in readings)
              Text(
                line,
                style: theme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }
}

/// What [point] is called: your radio may have no name of its own.
String losPointName(AppLocalizations l10n, LosPoint point) =>
    point.name.trim().isEmpty ? l10n.yourRadio : point.name;

String _kindName(AppLocalizations l10n, LosKind kind) => switch (kind) {
  LosKind.radio => l10n.yourRadio,
  LosKind.added => l10n.losAddedPoint,
  LosKind.place => l10n.losSavedPlace,
  LosKind.person => l10n.losContact,
  LosKind.repeater => l10n.kindRepeater,
};

IconData _kindIcon(LosKind kind) => switch (kind) {
  LosKind.radio => Icons.router,
  LosKind.added => Icons.push_pin_outlined,
  LosKind.place => Icons.place_outlined,
  LosKind.person => Icons.person_outline,
  LosKind.repeater => Icons.cell_tower,
};

class _PointPin extends StatelessWidget {
  const _PointPin({
    required this.point,
    required this.end,
    required this.onTap,
  });

  final LosPoint point;

  /// A or B when it's one end of the path.
  final String? end;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = losPointName(context.l10n, point);
    final letter = end;
    return Semantics(
      button: true,
      selected: letter != null,
      label: letter == null ? name : '$letter, $name',
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey('los-pin-${point.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: letter == null ? scheme.surface : scheme.primary,
              shape: BoxShape.circle,
              border: Border.all(
                color: letter == null ? scheme.outline : scheme.surface,
                width: 2,
              ),
            ),
            child: letter == null
                ? Icon(_kindIcon(point.kind), size: 18, color: scheme.onSurface)
                : Text(
                    letter,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// One end of the path, tapped to pick another point for it.
class _EndRow extends ConsumerWidget {
  const _EndRow({
    required this.letter,
    required this.point,
    required this.first,
  });

  final String letter;
  final LosPoint? point;
  final bool first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = point;
    return ListTile(
      key: ValueKey('los-end-$letter'),
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(child: Text(letter)),
      title: Text(p == null ? l10n.losPick : losPointName(l10n, p)),
      subtitle: p == null || p.kind == LosKind.radio
          ? null
          : Text(_kindName(l10n, p.kind)),
      trailing: const Icon(Icons.arrow_drop_down),
      onTap: () async {
        final id = await showModalBottomSheet<String>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => const _PointSheet(),
        );
        if (id == null || !context.mounted) return;
        unawaited(ref.read(losCheckProvider.notifier).choose(id, first: first));
      },
    );
  }
}

/// Every point there is, with a search box.
class _PointSheet extends ConsumerStatefulWidget {
  const _PointSheet();

  @override
  ConsumerState<_PointSheet> createState() => _PointSheetState();
}

class _PointSheetState extends ConsumerState<_PointSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final words = foldText(_query).split(' ');
    final points = [
      for (final p in ref.watch(losPointsProvider))
        if (words.every(foldText(losPointName(l10n, p)).contains)) p,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
              child: TextField(
                key: const ValueKey('los-search'),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: l10n.search,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: points.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(Gap.lg),
                        child: Text(
                          l10n.losNoPoints,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: points.length,
                      itemBuilder: (context, i) => ListTile(
                        key: ValueKey('los-pick-${points[i].id}'),
                        leading: Icon(_kindIcon(points[i].kind)),
                        title: Text(losPointName(l10n, points[i])),
                        subtitle: Text(_kindName(l10n, points[i].kind)),
                        onTap: () => Navigator.pop(context, points[i].id),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Checking extends StatelessWidget {
  const _Checking({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Row(
    spacing: Gap.md,
    children: [
      const SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      Expanded(child: Text(context.l10n.losChecking)),
      TextButton(
        key: const ValueKey('los-cancel'),
        onPressed: onCancel,
        child: Text(context.l10n.cancel),
      ),
    ],
  );
}

/// How the path does: in words, as a drawing, and spot by spot.
class _Findings extends ConsumerWidget {
  const _Findings({required this.path, required this.a, required this.onShow});

  final PathProfile path;
  final LosPoint a;

  /// Shows the point with this number on the map.
  final void Function(int at) onShow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unit = ref.watch(distanceUnitProvider);
    final theme = Theme.of(context).textTheme;
    final status = losStatus(path);
    final (icon, colour, word) = _statusFace(context, status);
    final room = path.smallestClearance ?? 0;
    final said = switch (status) {
      LosStatus.clear => l10n.losClearNote(heightLabel(room, unit)),
      LosStatus.marginal => l10n.losMarginalNote(heightLabel(room, unit)),
      LosStatus.blocked => l10n.losBlockedNote(heightLabel(-room, unit)),
      LosStatus.unknown =>
        path.samples.isEmpty ? l10n.losNoEnds : l10n.losMissing(path.missing),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Gap.sm,
            children: [
              Icon(icon, color: colour),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(word, style: theme.titleMedium),
                    Text(said),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (path.samples.isNotEmpty) ...[
          if (path.verdict != FresnelVerdict.unknown) ...[
            const SizedBox(height: Gap.md),
            FresnelVerdictRow(profile: path),
          ],
          // The gap in the drawing is explained even when a hill that is
          // known already settles it.
          if (path.missing > 0 && status != LosStatus.unknown) ...[
            const SizedBox(height: Gap.sm),
            Text(l10n.losMissing(path.missing), style: theme.bodySmall),
          ],
          const SizedBox(height: Gap.md),
          Semantics(
            label: l10n.terrainChartLabel,
            child: ExcludeSemantics(
              child: SizedBox(
                height: 200,
                child: CustomPaint(
                  painter: ProfilePainter(
                    profile: path,
                    scheme: Theme.of(context).colorScheme,
                  ),
                  size: Size.infinite,
                ),
              ),
            ),
          ),
          const SizedBox(height: Gap.sm),
          const ProfileLegend(),
        ],
        if (path.blockedStretches.isNotEmpty) ...[
          const SizedBox(height: Gap.md),
          Text(l10n.losBlockedSpots, style: theme.titleSmall),
          for (final (i, stretch) in path.blockedStretches.indexed)
            ListTile(
              key: ValueKey('los-blocked-$i'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.trip_origin,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                l10n.losBlockedAt(
                  ringLabel(path.samples[stretch.worst].distance, unit),
                  losPointName(l10n, a),
                ),
              ),
              subtitle: Text(
                l10n.losBlockedBy(
                  heightLabel(
                    path.samples[stretch.worst].ground! -
                        path.samples[stretch.worst].beam,
                    unit,
                  ),
                ),
              ),
              onTap: () => onShow(stretch.worst),
            ),
        ],
      ],
    );
  }
}

/// The antenna height at one end. The path follows it as it moves.
class _HeightSlider extends ConsumerWidget {
  const _HeightSlider({
    required this.point,
    required this.letter,
    required this.first,
  });

  final LosPoint? point;
  final String letter;
  final bool first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unit = ref.watch(distanceUnitProvider);
    final choices = ref.watch(terrainChoicesProvider);
    final height = first ? choices.losHeightA : choices.losHeightB;
    void use(double metres, {required bool save}) => ref
        .read(terrainChoicesProvider.notifier)
        .use(
          first
              ? choices.copyWith(losHeightA: metres)
              : choices.copyWith(losHeightB: metres),
          save: save,
        );
    final name = switch (point) {
      final p? => losPointName(l10n, p),
      null => letter,
    };
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.losHeightAt(name, heightLabel(height, unit))),
          Slider(
            key: ValueKey('los-height-$letter'),
            value: height,
            max: losMaxHeight,
            // A metre, or five feet, at a time.
            divisions: unit == DistanceUnit.imperial ? 80 : 122,
            semanticFormatterCallback: (v) => heightLabel(v, unit),
            onChanged: (v) => use(v, save: false),
            onChangeEnd: (v) => use(v, save: true),
          ),
        ],
      ),
    );
  }
}

/// The points added by hand, to rename and remove.
class _AddedPoints extends ConsumerWidget {
  const _AddedPoints({required this.onAdd});

  /// Adds one in the middle of the map.
  final VoidCallback onAdd;

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    AddedPoint point,
  ) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(name: point.name),
    );
    if (name == null || !context.mounted) return;
    await ref.read(addedPointsProvider.notifier).rename(point.id, name);
  }

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.losClearAsk),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    await ref.read(addedPointsProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final points = ref.watch(addedPointsProvider).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.losYourPoints,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        Text(l10n.losHowToAdd),
        for (final p in points)
          ListTile(
            key: ValueKey('los-added-${p.id}'),
            contentPadding: EdgeInsets.zero,
            title: Text(p.name),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l10n.losRename(p.name),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _rename(context, ref, p),
                ),
                IconButton(
                  tooltip: l10n.losRemove(p.name),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () =>
                      ref.read(addedPointsProvider.notifier).remove(p.id),
                ),
              ],
            ),
          ),
        Wrap(
          spacing: Gap.sm,
          children: [
            TextButton.icon(
              key: const ValueKey('los-add'),
              onPressed: onAdd,
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text(l10n.losAddMiddle),
            ),
            if (points.isNotEmpty)
              TextButton.icon(
                key: const ValueKey('los-clear'),
                onPressed: () => _clear(context, ref),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: Text(l10n.losClearAll),
              ),
          ],
        ),
      ],
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});

  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.losRename(widget.name)),
    content: TextField(
      key: const ValueKey('los-name'),
      controller: _name,
      autofocus: true,
      maxLength: maxPointName,
      decoration: InputDecoration(labelText: context.l10n.name),
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _name.text),
        child: Text(context.l10n.save),
      ),
    ],
  );
}
