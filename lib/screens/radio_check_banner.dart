import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/radio_check.dart';
import '../app/saved_networks.dart' show settingsSummary;
import '../l10n/l10n.dart';
import 'community_presets_screen.dart';

/// Says that the radio has no usable frequency settings, which stays until
/// it has, or that nobody is known to use them, which can be put away.
class RadioCheckBanner extends ConsumerWidget {
  const RadioCheckBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(radioCheckProvider);
    if (found == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final grave = found.trouble == RadioTrouble.unusable;
    final ink = grave ? scheme.onErrorContainer : scheme.onTertiaryContainer;
    void pick() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const CommunityPresetsScreen()),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        key: const ValueKey('radio-check-banner'),
        color: grave ? scheme.errorContainer : scheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                grave
                    ? l10n.gautRadioUnusable
                    : l10n.gautRadioUnknown(settingsSummary(found.settings)),
                style: TextStyle(color: ink),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  spacing: 4,
                  children: [
                    if (!grave)
                      TextButton(
                        onPressed: () => settingsAreMeant(ref, found.settings),
                        child: Text(l10n.gautRadioFine),
                      ),
                    FilledButton.tonal(
                      onPressed: pick,
                      child: Text(l10n.gautRadioPick),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
