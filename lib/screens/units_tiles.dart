import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/range_rings.dart' show DistanceUnit, distanceUnitFor;
import '../app/units.dart';
import '../l10n/l10n.dart';

/// The setting for distances and heights.
class DistanceUnitTile extends ConsumerWidget {
  const DistanceUnitTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(unitChoicesProvider).distance;
    final auto = switch (distanceUnitFor(ref.watch(phoneRegionProvider))) {
      DistanceUnit.metric => 'km',
      DistanceUnit.imperial => 'mi',
    };
    String label(UnitChoice c) => switch (c) {
      UnitChoice.automatic => l10n.gshrUnitsAuto(auto),
      UnitChoice.metric => l10n.gshrUnitsMetric,
      UnitChoice.imperial => l10n.gshrUnitsImperial,
    };
    return ListTile(
      key: const Key('distance-unit'),
      leading: const Icon(Icons.straighten),
      title: Text(l10n.gshrUnits),
      subtitle: Text(label(current)),
      onTap: () => unawaited(
        _pick(
          context,
          title: l10n.gshrUnits,
          note: l10n.gshrUnitsNote,
          current: current,
          choices: {for (final c in UnitChoice.values) c: label(c)},
          keyPrefix: 'distance-unit',
          onPicked: ref.read(unitChoicesProvider.notifier).setDistance,
        ),
      ),
    );
  }
}

/// The setting for temperatures.
class TemperatureUnitTile extends ConsumerWidget {
  const TemperatureUnitTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(unitChoicesProvider).temperature;
    final auto = temperatureUnitFor(ref.watch(phoneRegionProvider)).symbol;
    String label(TemperatureChoice c) => switch (c) {
      TemperatureChoice.automatic => l10n.gshrUnitsAuto(auto),
      TemperatureChoice.celsius => TemperatureUnit.celsius.symbol,
      TemperatureChoice.fahrenheit => TemperatureUnit.fahrenheit.symbol,
    };
    return ListTile(
      key: const Key('temperature-unit'),
      leading: const Icon(Icons.thermostat),
      title: Text(l10n.gshrTemperature),
      subtitle: Text(label(current)),
      onTap: () => unawaited(
        _pick(
          context,
          title: l10n.gshrTemperature,
          current: current,
          choices: {for (final c in TemperatureChoice.values) c: label(c)},
          keyPrefix: 'temperature-unit',
          onPicked: ref.read(unitChoicesProvider.notifier).setTemperature,
        ),
      ),
    );
  }
}

Future<void> _pick<T extends Enum>(
  BuildContext context, {
  required String title,
  required T current,
  required Map<T, String> choices,
  required String keyPrefix,
  required Future<void> Function(T) onPicked,
  String? note,
}) async {
  final picked = await showDialog<T>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(title),
      children: [
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(note),
          ),
        RadioGroup<T>(
          groupValue: current,
          onChanged: (v) => Navigator.of(dialog).pop(v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final MapEntry(key: choice, value: label) in choices.entries)
                RadioListTile<T>(
                  key: Key('$keyPrefix-${choice.name}'),
                  value: choice,
                  title: Text(label),
                ),
            ],
          ),
        ),
      ],
    ),
  );
  if (picked != null) await onPicked(picked);
}
