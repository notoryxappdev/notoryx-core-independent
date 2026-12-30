import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/mesh_alerts.dart';
import '../l10n/l10n.dart';

/// Says that the radio is connected but no longer answers, and offers to
/// connect again. Goes away by itself once the radio answers.
class SilentLinkBanner extends ConsumerWidget {
  const SilentLinkBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(silentLinkProvider)) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: MaterialBanner(
        backgroundColor: scheme.errorContainer,
        leading: Icon(Icons.sensors_off, color: scheme.onErrorContainer),
        content: Text(
          context.l10n.alertSilentBanner,
          style: TextStyle(color: scheme.onErrorContainer),
        ),
        // Beside the text there's no room for it with large type.
        forceActionsBelow: true,
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: scheme.onErrorContainer,
            ),
            onPressed: () => ref.read(connectionProvider.notifier).reconnect(),
            child: Text(context.l10n.alertReconnect),
          ),
        ],
      ),
    );
  }
}
