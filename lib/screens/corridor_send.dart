import 'package:flutter/material.dart';

import '../app/corridor.dart';
import '../l10n/l10n.dart';

/// Asks how far a channel message may go from the radio, and gives the
/// radius code of the choice, or null if the person backed out.
Future<int?> pickCorridorSize(BuildContext context, {required int current}) =>
    showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final l10n = context.l10n;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(l10n.corridorChoose),
                subtitle: Text(l10n.corridorChooseDetail),
              ),
              for (final km in corridorSendKm)
                ListTile(
                  key: ValueKey('corridor-km-$km'),
                  leading: const Icon(Icons.radar),
                  title: Text(l10n.areaRadiusValue('$km')),
                  selected: corridorRadiusCode(km) == current,
                  onTap: () => Navigator.pop(context, corridorRadiusCode(km)),
                ),
            ],
          ),
        );
      },
    );

/// Says above the message box that the next messages are limited, with a way
/// to take the limit off.
class CorridorBanner extends StatelessWidget {
  const CorridorBanner({required this.km, required this.onRemove, super.key});

  final String km;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: ColoredBox(
        color: scheme.secondaryContainer,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Icon(Icons.radar, size: 20, color: scheme.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.l10n.corridorBanner(km),
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            ),
            IconButton(
              key: const ValueKey('corridor-remove'),
              tooltip: context.l10n.corridorRemove,
              color: scheme.onSecondaryContainer,
              onPressed: onRemove,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}
