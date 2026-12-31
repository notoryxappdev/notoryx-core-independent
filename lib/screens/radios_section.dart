import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'radios_screen.dart';

/// The person's radios on the connection page: the way to several at once,
/// and those with chats saved on this phone, to read without a radio.
class RadiosSection extends ConsumerWidget {
  const RadiosSection({super.key});

  /// What to say under a saved radio. Two radios can have the same name (a
  /// reset radio comes back with a new key), so those show which is which.
  static String _detail(BuildContext context, Radio radio, List<Radio> saved) {
    if (saved.where((r) => r.name == radio.name).length < 2) {
      return context.l10n.readChatsContactsAndTheMap;
    }
    return context.l10n.savedRadioDetail(
      radio.publicKey.substring(0, 8),
      MaterialLocalizations.of(context).formatShortDate(
        DateTime.fromMillisecondsSinceEpoch(radio.lastConnectedAt),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(connectionProvider);
    // With a radio in use, its own chats are what the app shows.
    // Under the cover the names of the others stay out of sight.
    if (state is Connected ||
        state is Reconnecting ||
        ref.watch(coverModeProvider)) {
      return const RadiosCard();
    }
    final saved = ref.watch(savedRadiosProvider).value ?? const [];
    return Column(
      children: [
        const RadiosCard(),
        for (final radio in saved.where(
          (r) => state is! ViewingSaved || state.radioKey != r.publicKey,
        ))
          ListTile(
            leading: const Icon(Icons.forum_outlined),
            title: Text(context.l10n.openSavedChats(radio.name)),
            subtitle: Text(_detail(context, radio, saved)),
            enabled: state is! Connecting,
            onTap: () {
              ref
                  .read(connectionProvider.notifier)
                  .viewSaved(radioKey: radio.publicKey, radioName: radio.name);
              Navigator.of(context).maybePop();
            },
          ),
      ],
    );
  }
}
