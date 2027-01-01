import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/alert_choices.dart';
import '../app/connection.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';

String _showsLabel(AppLocalizations l10n, AlertShows shows) => switch (shows) {
  AlertShows.everything => l10n.clangShowsAll,
  AlertShows.offLockScreen => l10n.clangShowsUnlocked,
  AlertShows.nothing => l10n.clangShowsNothing,
};

/// The switches for alerts about direct messages and channels, and how much
/// of a message an alert shows.
class MessageAlertTiles extends ConsumerWidget {
  const MessageAlertTiles({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final now = ref.watch(alertChoicesProvider).value ?? const AlertChoices();
    final store = ref.read(storeProvider);
    final android = defaultTargetPlatform == TargetPlatform.android;
    return Column(
      children: [
        SwitchListTile(
          key: const ValueKey('alerts-direct'),
          secondary: const Icon(Icons.chat_bubble_outline),
          title: Text(l10n.clangAlertDirect),
          subtitle: Text(l10n.clangAlertDirectDetail),
          value: now.direct,
          onChanged: (on) =>
              setMessageAlerts(store, MessageKind.direct, on: on),
        ),
        SwitchListTile(
          key: const ValueKey('alerts-channels'),
          secondary: const Icon(Icons.tag),
          title: Text(l10n.clangAlertChannels),
          subtitle: Text(l10n.clangAlertChannelsDetail),
          value: now.channels,
          onChanged: (on) =>
              setMessageAlerts(store, MessageKind.channel, on: on),
        ),
        ChoiceTile<AlertShows>(
          key: const ValueKey('alerts-shows'),
          icon: Icons.visibility_outlined,
          title: l10n.clangShows,
          detail: [
            l10n.clangShowsDetail,
            if (!android) l10n.clangShowsSystem,
          ].join('\n'),
          value: now.shows,
          choices: {
            for (final s in AlertShows.offered) s: _showsLabel(l10n, s),
          },
          onChanged: (shows) => setAlertShows(store, shows),
        ),
      ],
    );
  }
}
