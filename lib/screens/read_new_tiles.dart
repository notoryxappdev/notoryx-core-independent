import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/read_aloud.dart';
import '../app/read_new.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';

/// Which new messages are read aloud, and a way to hear how that sounds.
class ReadNewTiles extends ConsumerWidget {
  const ReadNewTiles({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final now = ref.watch(readNewProvider).value ?? ReadNew.never;
    final silent = ref.watch(hasVoiceProvider).value == false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChoiceTile<ReadNew>(
          key: const ValueKey('read-new'),
          icon: Icons.record_voice_over_outlined,
          title: l10n.clangRead,
          value: now,
          choices: {
            ReadNew.never: l10n.never,
            ReadNew.direct: l10n.clangReadDirect,
            ReadNew.all: l10n.clangReadAll,
          },
          onChanged: (which) => setReadNew(ref.read(storeProvider), which),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            [
              if (silent) l10n.clangReadNoVoice,
              l10n.clangReadDetail,
            ].join('\n\n'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('read-try'),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  await ref
                      .read(readingAloudProvider.notifier)
                      .now(l10n.clangReadSample);
                } on Object {
                  messenger.showSnackBar(
                    SnackBar(content: Text(l10n.cantReadAloud)),
                  );
                }
              },
              icon: const Icon(Icons.volume_up_outlined),
              label: Text(l10n.clangReadTry),
            ),
          ),
        ),
      ],
    );
  }
}
