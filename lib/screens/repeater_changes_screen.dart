import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/repeater_changes.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/time_ago.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';
import 'wardrive_screen.dart' show askFirst;

/// Alerts for a favourite repeater gone quiet and for a new one nearby, and
/// the ones there have been.
class RepeaterChangesScreen extends ConsumerWidget {
  const RepeaterChangesScreen({super.key});

  Future<void> _clear(
    BuildContext context,
    WidgetRef ref,
    String radioKey,
  ) async {
    final yes = await askFirst(
      context,
      title: context.l10n.chgClearTitle,
      body: context.l10n.chgClearBody,
      yes: context.l10n.clear,
    );
    if (yes) await clearRepeaterChanges(ref.read(storeProvider), radioKey);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final settings = ref.watch(repeaterAlertSettingsProvider).value;
    final save = ref.read(repeaterAlertSettingsProvider.notifier).save;
    final changes = radioKey == null
        ? const <RepeaterChange>[]
        : ref.watch(repeaterChangesProvider(radioKey)).value ?? const [];
    final now = ref.read(safetyClockProvider)();
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.chgTitle),
        actions: [
          if (radioKey != null && changes.isNotEmpty)
            IconButton(
              tooltip: l10n.chgClear,
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _clear(context, ref, radioKey),
            ),
        ],
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.onlyWhileTheAppIsRunning),
          ),
          if (settings != null) ...[
            ChoiceTile<int>(
              title: l10n.chgQuiet,
              detail: l10n.chgQuietNote,
              value: settings.quietHours,
              choices: {
                for (final h in RepeaterAlertSettings.quietChoices)
                  h: h == 0 ? l10n.off : l10n.everyHours(h),
              },
              onChanged: (h) => save(settings.copyWith(quietHours: h)),
            ),
            SwitchListTile(
              title: Text(l10n.chgNear),
              subtitle: Text(l10n.chgNearNote),
              value: settings.newNearby,
              onChanged: (on) => save(settings.copyWith(newNearby: on)),
            ),
          ],
          const Divider(),
          if (changes.isEmpty) ListTile(title: Text(l10n.chgEmpty)),
          for (final c in changes)
            Builder(
              builder: (context) {
                final (:title, :body) = repeaterChangeText(l10n, c);
                return ListTile(
                  leading: Icon(
                    c.kind == RepeaterChangeKind.quiet
                        ? Icons.portable_wifi_off
                        : Icons.cell_tower,
                  ),
                  title: Text(title),
                  subtitle: Text(
                    '$body\n'
                    '${timeAgo(c.at.millisecondsSinceEpoch ~/ 1000, now, l10n)}',
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
