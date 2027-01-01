import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/mesh_health.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import 'repeater_test_screen.dart';

String healthLevelText(AppLocalizations l10n, HealthLevel level) =>
    switch (level) {
      HealthLevel.strong => l10n.healthStrong,
      HealthLevel.good => l10n.healthGood,
      HealthLevel.weak => l10n.healthWeak,
      HealthLevel.poor => l10n.healthPoor,
    };

/// Bars that fill with the level, so the level never rests on colour alone.
IconData _levelIcon(HealthLevel level) => switch (level) {
  HealthLevel.strong => Icons.signal_cellular_alt,
  HealthLevel.good => Icons.signal_cellular_alt_2_bar,
  HealthLevel.weak => Icons.signal_cellular_alt_1_bar,
  HealthLevel.poor => Icons.signal_cellular_connected_no_internet_0_bar,
};

Color _levelColour(CorePalette colours, HealthLevel level) => switch (level) {
  HealthLevel.strong || HealthLevel.good => colours.signal,
  HealthLevel.weak => colours.warn,
  HealthLevel.poor => colours.alert,
};

/// What to try about the weakest part, or that all is well.
String healthTip(AppLocalizations l10n, HealthFactor? weakest) =>
    switch (weakest) {
      null => l10n.healthAllGood,
      HealthFactor.repeaters => l10n.healthTipRepeaters,
      HealthFactor.delivery => l10n.healthTipDelivery,
      HealthFactor.activity => l10n.healthTipActivity,
      HealthFactor.signal => l10n.healthTipSignal,
      HealthFactor.noise => l10n.gautHealthTipNoise,
      HealthFactor.air => l10n.gautHealthTipAir,
    };

/// One line on Home: the mesh health score, its level in words and
/// what to try. Tapping it shows how the score was worked out. Shows nothing
/// with no radio connected.
class MeshHealthStrip extends ConsumerWidget {
  const MeshHealthStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(meshHealthProvider);
    if (health == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final colours = CorePalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: CoreTile(
        child: ListTile(
          key: const ValueKey('mesh-health'),
          leading: Icon(
            _levelIcon(health.level),
            color: _levelColour(colours, health.level),
          ),
          title: Text(
            l10n.meshHealthLine(
              health.score,
              healthLevelText(l10n, health.level),
            ),
          ),
          subtitle: Text(healthTip(l10n, health.weakest), maxLines: 3),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (_) => const MeshHealthSheet(),
          ),
        ),
      ),
    );
  }
}

/// How the score was worked out, part by part, with a way to test it.
class MeshHealthSheet extends ConsumerWidget {
  const MeshHealthSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(meshHealthProvider);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    if (health == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(l10n.connectToTheRadioFirst),
      );
    }
    final i = health.inputs;
    final sent = i.delivered + i.failed;
    String part(HealthFactor f) => switch (f) {
      HealthFactor.repeaters => l10n.healthRepeaters,
      HealthFactor.delivery => l10n.healthDelivery,
      HealthFactor.activity => l10n.healthActivity,
      HealthFactor.signal => l10n.healthSignal,
      HealthFactor.noise => l10n.gautHealthNoise,
      HealthFactor.air => l10n.gautHealthAir,
    };
    String value(HealthFactor f) => switch (f) {
      HealthFactor.repeaters => '${i.repeatersHeard}',
      HealthFactor.delivery =>
        sent == 0
            ? l10n.healthDeliveryNone
            : l10n.healthDeliveryValue(i.delivered, sent),
      HealthFactor.activity => '${i.packetsHeard}',
      HealthFactor.signal => switch (i.medianSnr) {
        null => l10n.healthSignalNone,
        final snr => '${snr.toStringAsFixed(1)} dB',
      },
      HealthFactor.noise => switch (i.noiseFloor) {
        null => l10n.gautHealthUnknown,
        final dbm => '$dbm dBm',
      },
      HealthFactor.air => switch (i.airPercent) {
        null => l10n.gautHealthUnknown,
        final percent => '${percent.round()}%',
      },
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.meshHealth, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              l10n.meshHealthLine(
                health.score,
                healthLevelText(l10n, health.level),
              ),
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(healthTip(l10n, health.weakest)),
            const SizedBox(height: 16),
            for (final f in HealthFactor.values)
              Padding(
                key: ValueKey('health-${f.name}'),
                padding: const EdgeInsets.only(bottom: 12),
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(part(f))),
                          Text(
                            value(f),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ExcludeSemantics(
                        child: LinearProgressIndicator(
                          value: (health.points[f] ?? 0) / f.maxPoints,
                          minHeight: 4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Text(
              l10n.healthExplain,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              key: const ValueKey('health-repeater-test'),
              icon: const Icon(Icons.cell_tower),
              label: Text(l10n.nearbyRepeaterTest),
              onPressed: () {
                // The sheet's context goes with it, so hold the navigator.
                final navigator = Navigator.of(context);
                navigator.pop();
                navigator.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RepeaterTestScreen(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
