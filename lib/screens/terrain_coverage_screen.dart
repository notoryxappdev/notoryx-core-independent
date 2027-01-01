import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/units.dart';
import '../app/range_rings.dart';
import '../app/terrain_coverage.dart';
import '../app/terrain_store.dart';
import '../app/terrain_survey.dart';
import '../l10n/l10n.dart';
import '../presets/area_presets_provider.dart' show radioPositionProvider;
import '../theme/core_palette.dart';
import '../widgets/notice.dart';
import 'terrain_widgets.dart';
import '../widgets/light_tap.dart';

/// Antenna coverage by terrain as a page of its own.
class TerrainCoverageScreen extends StatelessWidget {
  const TerrainCoverageScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.terrainCovTitle)),
    body: const TerrainCoverageView(),
  );
}

/// How far an antenna reaches over the ground around it, on a map, with
/// spots to keep and compare. It has no app bar of its own, so it can be a
/// tab on another page; it fills the height it's given.
class TerrainCoverageView extends ConsumerStatefulWidget {
  const TerrainCoverageView({super.key});

  @override
  ConsumerState<TerrainCoverageView> createState() =>
      _TerrainCoverageViewState();
}

class _TerrainCoverageViewState extends ConsumerState<TerrainCoverageView> {
  final _map = MapController();

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  /// The four edges of the circle round [on], to fit the map to.
  static List<LatLng> _edges(SurveyedGround on) => [
    for (final bearing in const [0.0, 90.0, 180.0, 270.0])
      pointAt(on.origin, on.radius, bearing),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final survey = ref.watch(terrainSurveyProvider);
    final radio = ref.watch(radioPositionProvider);
    final origin =
        survey.ground?.origin ??
        survey.picked ??
        (radio == null ? null : LatLng(radio.lat, radio.lon));
    ref.listen(terrainSurveyProvider.select((s) => s.ground), (_, ground) {
      if (ground != null) showOnMap(_map, _edges(ground));
    });
    final latest = ref.watch(coverageEstimateProvider).value;
    // An estimate for ground that's no longer shown is left out.
    final drawn =
        latest != null && identical(latest.on.ground, survey.ground?.ground)
        ? latest
        : null;
    final kept = ref.watch(keptSpotsProvider).value ?? const [];
    final controller = ref.read(terrainSurveyProvider.notifier);
    return TerrainPanes(
      map: TerrainMap(
        controller: _map,
        focus: switch (survey.ground) {
          final ground? => _edges(ground),
          null => [?origin],
        },
        onPlace: controller.pick,
        layers: [
          if (drawn != null) CoverageDots(drawn: drawn),
          MarkerLayer(
            markers: [
              for (final spot in kept)
                Marker(
                  point: spot.at,
                  width: 48,
                  height: 48,
                  child: _KeptPin(
                    letter: spot.letter,
                    onTap: () => controller.show(spot),
                  ),
                ),
              if (origin != null)
                Marker(
                  point: origin,
                  width: 40,
                  height: 40,
                  child: IgnorePointer(
                    child: Icon(
                      Icons.settings_input_antenna,
                      size: 32,
                      color: Theme.of(context).colorScheme.primary,
                      semanticLabel: l10n.terrainAntennaMarker,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      panel: [
        Text(l10n.terrainCovIntro),
        const SizedBox(height: Gap.md),
        _SpotRow(
          origin: origin,
          picked: survey.picked != null,
          hasRadio: radio != null,
          onRadio: () => controller.pick(null),
          onMiddle: () => controller.pick(_map.camera.center),
        ),
        const _HeightAndRadius(),
        const SizedBox(height: Gap.md),
        if (survey.problem case final problem?)
          TerrainProblemCard(problem: problem, onRetry: controller.estimate)
        else if (survey.busy)
          _Fetching(done: survey.progress!, onCancel: controller.cancel)
        else
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              key: const ValueKey('terrain-estimate'),
              onPressed: origin == null ? null : controller.estimate,
              icon: const Icon(Icons.terrain),
              label: Text(l10n.terrainEstimate),
            ),
          ),
        const SizedBox(height: Gap.md),
        if (drawn != null) _Results(drawn: drawn),
        const TerrainEstimateNote(),
        const AirBendPicker(),
        const _KeptList(),
      ],
    );
  }
}

/// The points of an estimate: big green dots for a good signal, small amber
/// ones for a weak one and grey rings where nothing is known. Places without
/// a signal stay empty.
class CoverageDots extends StatelessWidget {
  const CoverageDots({super.key, required this.drawn});

  final DrawnEstimate drawn;

  @override
  Widget build(BuildContext context) {
    final points = coveragePoints(drawn.on.origin, drawn.on.radius);
    final grades = drawn.estimate.grades;
    return IgnorePointer(
      child: CircleLayer(
        circles: [
          for (var i = 0; i < grades.length; i++)
            ?switch (grades[i]) {
              CoverageGrade.strong => CircleMarker(
                point: points[i + 1],
                radius: 5,
                color: terrainGoodColour.withValues(alpha: 0.8),
              ),
              CoverageGrade.weak => CircleMarker(
                point: points[i + 1],
                radius: 3,
                color: terrainWeakColour,
              ),
              CoverageGrade.unknown => CircleMarker(
                point: points[i + 1],
                radius: 3,
                color: Colors.transparent,
                borderColor: Colors.grey,
                borderStrokeWidth: 1.5,
              ),
              CoverageGrade.none => null,
            },
        ],
      ),
    );
  }
}

class _KeptPin extends StatelessWidget {
  const _KeptPin({required this.letter, required this.onTap});

  final String letter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: context.l10n.terrainShowSpot(letter),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              shape: BoxShape.circle,
              border: Border.all(color: scheme.primary, width: 2),
            ),
            child: Text(
              letter,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                color: scheme.onPrimaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the antenna is, and ways to move it.
class _SpotRow extends StatelessWidget {
  const _SpotRow({
    required this.origin,
    required this.picked,
    required this.hasRadio,
    required this.onRadio,
    required this.onMiddle,
  });

  final LatLng? origin;
  final bool picked;
  final bool hasRadio;
  final VoidCallback onRadio;
  final VoidCallback onMiddle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final at = origin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (at != null)
          Text(
            picked
                ? l10n.terrainSpotPicked(
                    '${at.latitude.toStringAsFixed(5)}, '
                    '${at.longitude.toStringAsFixed(5)}',
                  )
                : l10n.terrainSpotRadio,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        Text(l10n.terrainHoldMap),
        Wrap(
          spacing: Gap.sm,
          children: [
            TextButton.icon(
              key: const ValueKey('terrain-middle'),
              onPressed: onMiddle,
              icon: const Icon(Icons.filter_center_focus),
              label: Text(l10n.terrainUseMiddle),
            ),
            if (picked && hasRadio)
              TextButton.icon(
                key: const ValueKey('terrain-use-radio'),
                onPressed: onRadio,
                icon: const Icon(Icons.router),
                label: Text(l10n.terrainUseRadio),
              ),
          ],
        ),
      ],
    );
  }
}

class _HeightAndRadius extends ConsumerWidget {
  const _HeightAndRadius();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final choices = ref.watch(terrainChoicesProvider);
    final unit = ref.watch(distanceUnitProvider);
    final title = Theme.of(context).textTheme.titleSmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: Gap.sm),
        Text(l10n.terrainAntennaHeight, style: title),
        Wrap(
          spacing: Gap.sm,
          children: [
            for (final height in coverageHeights)
              ChoiceChip(
                key: ValueKey('terrain-height-${height.round()}'),
                label: Text(heightLabel(height, unit)),
                selected: choices.coverageHeight == height,
                onSelected: ticked(
                  (_) => ref
                      .read(terrainChoicesProvider.notifier)
                      .use(choices.copyWith(coverageHeight: height)),
                ),
              ),
          ],
        ),
        const SizedBox(height: Gap.sm),
        Text(l10n.terrainLookOut, style: title),
        Wrap(
          spacing: Gap.sm,
          children: [
            for (final radius in coverageRadii)
              ChoiceChip(
                key: ValueKey('terrain-radius-${radius ~/ 1000}'),
                label: Text(ringLabel(radius, unit)),
                selected: choices.coverageRadius == radius,
                onSelected: ticked(
                  (_) => ref
                      .read(terrainSurveyProvider.notifier)
                      .setRadius(radius),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Fetching extends StatelessWidget {
  const _Fetching({required this.done, required this.onCancel});

  final double done;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Row(
    spacing: Gap.md,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Gap.xs,
          children: [
            Text(context.l10n.terrainFetching((done * 100).round())),
            ExcludeSemantics(child: LinearProgressIndicator(value: done)),
          ],
        ),
      ),
      TextButton(
        key: const ValueKey('terrain-cancel'),
        onPressed: onCancel,
        child: Text(context.l10n.cancel),
      ),
    ],
  );
}

/// The shares and the farthest place, which are the map's legend too.
class _Results extends ConsumerWidget {
  const _Results({required this.drawn});

  final DrawnEstimate drawn;

  Future<void> _keep(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final on = drawn.on;
    final height = ref.read(terrainChoicesProvider).coverageHeight;
    final outcome = await ref
        .read(keptSpotsProvider.notifier)
        .keep(
          at: on.origin,
          height: height,
          radius: on.radius,
          ground: on.ground,
        );
    if (!context.mounted) return;
    showNotice(context, switch (outcome) {
      KeepOutcome.kept => l10n.terrainKept,
      KeepOutcome.already => l10n.terrainKeptAlready,
      KeepOutcome.full => l10n.terrainKeptFull,
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unit = ref.watch(distanceUnitProvider);
    final small = Theme.of(context).textTheme.bodySmall;
    final estimate = drawn.estimate;
    if (drawn.on.ground.first == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: Gap.md),
        child: Text(l10n.terrainNoGround),
      );
    }
    final budget = ref.watch(radioBudgetProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (estimate.hasBudget) ...[
          _ShareRow(CoverageGrade.strong, l10n.terrainGood, estimate),
          _ShareRow(CoverageGrade.weak, l10n.terrainWeak, estimate),
          _ShareRow(CoverageGrade.none, l10n.terrainNone, estimate),
        ] else ...[
          _ShareRow(CoverageGrade.strong, l10n.terrainInView, estimate),
          _ShareRow(CoverageGrade.none, l10n.terrainHidden, estimate),
        ],
        if (estimate.share(CoverageGrade.unknown) > 0)
          _ShareRow(CoverageGrade.unknown, l10n.terrainUnknown, estimate),
        const SizedBox(height: Gap.xs),
        Text(l10n.terrainByArea, style: small),
        const SizedBox(height: Gap.sm),
        Text(
          estimate.farthest == 0
              ? l10n.terrainFarthestNone
              : l10n.terrainFarthest(ringLabel(estimate.farthest, unit)),
          key: const ValueKey('terrain-farthest'),
        ),
        const SizedBox(height: Gap.sm),
        Text(
          !estimate.hasBudget || budget == null
              ? l10n.terrainWithoutRadio
              : l10n.terrainWithRadio(
                  budget.txPowerDbm,
                  mhzText(budget.mhz),
                  heightLabel(coverageReceiverHeight, unit),
                ),
          style: small,
        ),
        Text(
          l10n.terrainDetail(
            ringLabel(drawn.on.radius / coverageSteps, unit),
            coverageDirections,
          ),
          style: small,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.sm),
          child: OutlinedButton.icon(
            key: const ValueKey('terrain-keep'),
            onPressed: () => _keep(context, ref),
            icon: const Icon(Icons.bookmark_add_outlined),
            label: Text(l10n.terrainKeep),
          ),
        ),
      ],
    );
  }
}

/// "42%", and "<1%" where a little would otherwise look like nothing.
String shareText(double share) {
  final percent = (share * 100).round();
  return percent == 0 && share > 0 ? '<1%' : '$percent%';
}

class _ShareRow extends StatelessWidget {
  const _ShareRow(this.grade, this.label, this.estimate);

  final CoverageGrade grade;
  final String label;
  final CoverageEstimate estimate;

  @override
  Widget build(BuildContext context) {
    final (double size, Color fill, Color edge) = switch (grade) {
      CoverageGrade.strong => (14, terrainGoodColour, terrainGoodColour),
      CoverageGrade.weak => (8, terrainWeakColour, terrainWeakColour),
      CoverageGrade.unknown => (8, Colors.transparent, Colors.grey),
      CoverageGrade.none => (0, Colors.transparent, Colors.transparent),
    };
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          spacing: Gap.sm,
          children: [
            SizedBox.square(
              dimension: 18,
              child: Center(
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: fill,
                    shape: BoxShape.circle,
                    border: Border.all(color: edge, width: 1.5),
                  ),
                ),
              ),
            ),
            Expanded(child: Text(label)),
            Text(
              shareText(estimate.share(grade)),
              key: ValueKey('terrain-share-${grade.name}'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// The kept spots, ranked among those with the same radius.
class _KeptList extends ConsumerWidget {
  const _KeptList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rated = ref.watch(ratedSpotsProvider).value ?? const [];
    if (rated.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    final unit = ref.watch(distanceUnitProvider);
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: Gap.md),
        Semantics(
          header: true,
          child: Text(l10n.terrainKeptTitle, style: theme.titleMedium),
        ),
        Text(l10n.terrainKeptNote, style: theme.bodySmall),
        for (final group in rankSpots(rated)) ...[
          const SizedBox(height: Gap.md),
          Text(
            l10n.terrainKeptGroup(ringLabel(group.radius, unit)),
            style: theme.titleSmall,
          ),
          for (final (place, rated) in group.spots.indexed)
            _KeptTile(rated: rated, best: place == 0 && group.spots.length > 1),
        ],
      ],
    );
  }
}

class _KeptTile extends ConsumerWidget {
  const _KeptTile({required this.rated, required this.best});

  final RatedSpot rated;
  final bool best;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unit = ref.watch(distanceUnitProvider);
    final (:spot, :estimate) = rated;
    final unknown = estimate.share(CoverageGrade.unknown);
    final lines = [
      if (best) l10n.terrainBest,
      if (estimate.hasBudget) ...[
        '${l10n.terrainGood}: '
            '${shareText(estimate.share(CoverageGrade.strong))}',
        '${l10n.terrainWeak}: '
            '${shareText(estimate.share(CoverageGrade.weak))}',
      ] else
        '${l10n.terrainInView}: '
            '${shareText(estimate.share(CoverageGrade.strong))}',
      if (unknown > 0) '${l10n.terrainUnknown}: ${shareText(unknown)}',
      l10n.terrainFarthest(ringLabel(estimate.farthest, unit)),
    ];
    return ListTile(
      key: ValueKey('terrain-kept-${spot.letter}'),
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(child: Text(spot.letter)),
      title: Text(
        l10n.terrainKeptSpot(spot.letter, heightLabel(spot.height, unit)),
      ),
      subtitle: Text(lines.join('\n')),
      onTap: () => ref.read(terrainSurveyProvider.notifier).show(spot),
      trailing: IconButton(
        tooltip: l10n.terrainRemoveSpot(spot.letter),
        icon: const Icon(Icons.delete_outline),
        onPressed: () =>
            ref.read(keptSpotsProvider.notifier).remove(spot.letter),
      ),
    );
  }
}
