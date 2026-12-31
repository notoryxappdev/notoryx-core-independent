import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/battery_level.dart';
import '../app/connection.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';
import 'battery_watch_screen.dart' show batteryChemistryName;

/// Picks what a repeater's battery is made of, or nothing.
class BatteryTypeField extends StatelessWidget {
  const BatteryTypeField({
    required this.value,
    required this.onChanged,
    super.key,
  });

  /// Null while nobody picked one.
  final BatteryChemistry? value;
  final ValueChanged<BatteryChemistry?> onChanged;

  @override
  Widget build(BuildContext context) =>
      DropdownButtonFormField<BatteryChemistry?>(
        key: ValueKey(value),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: context.l10n.battChemistry),
        items: [
          DropdownMenuItem(child: Text(context.l10n.bcellNotPicked)),
          for (final c in BatteryChemistry.values)
            DropdownMenuItem(value: c, child: Text(batteryChemistryName(c))),
        ],
        onChanged: onChanged,
      );
}

/// Picks what the battery of the person's own radio is made of.
class OwnBatteryTypeTile extends ConsumerWidget {
  const OwnBatteryTypeTile({required this.radioKey, super.key});

  final String radioKey;

  static const _none = '';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return ChoiceTile<String>(
      key: const ValueKey('own-battery-type'),
      icon: Icons.battery_std,
      title: l10n.battChemistry,
      detail: l10n.bcellEstimate,
      value: ref.watch(ownBatteryTypeProvider(radioKey)).value?.id ?? _none,
      choices: {
        _none: l10n.bcellNotPicked,
        for (final c in BatteryChemistry.values) c.id: batteryChemistryName(c),
      },
      onChanged: (id) => saveOwnBatteryType(
        ref.read(storeProvider),
        radioKey,
        BatteryChemistry.tryFrom(id),
      ),
    );
  }
}
