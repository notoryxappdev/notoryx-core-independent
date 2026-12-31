import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/network_scan.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';

/// Says that messages wait because the radio is on another network, with a
/// way to end that.
class AwayBanner extends ConsumerWidget {
  const AwayBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final away = ref.watch(awayFromHomeNetworkProvider);
    final running = ref.watch(networkScanProvider.select((s) => s.running));
    final scan = ref.read(networkScanProvider.notifier);
    // Putting the settings back only takes a moment.
    if (away == null || (away == AwayReason.scanning && !running)) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        key: const ValueKey('away-banner'),
        color: scheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                running ? l10n.netAwayScanning : l10n.netAwayNotBack,
                style: TextStyle(color: scheme.onTertiaryContainer),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  spacing: 4,
                  children: [
                    if (running)
                      TextButton(
                        onPressed: scan.cancel,
                        child: Text(l10n.cancelScan),
                      )
                    else ...[
                      TextButton(
                        onPressed: scan.settingsAreFine,
                        child: Text(l10n.netSettingsFine),
                      ),
                      FilledButton.tonal(
                        onPressed: scan.restoreNow,
                        child: Text(l10n.netPutBack),
                      ),
                    ],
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
