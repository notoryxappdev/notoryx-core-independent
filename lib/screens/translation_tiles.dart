import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/chat_translation.dart';
import '../app/translate.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';

/// Translating messages as they come, and what is written before it goes
/// out.
class TranslationTiles extends ConsumerWidget {
  const TranslationTiles({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final translator = ref.watch(translatorProvider);
    if (translator == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(l10n.clangTrNone),
      );
    }
    final setup =
        ref.watch(translationSetupProvider).value ?? const TranslationSetup();
    final choices = ref.read(translationChoicesProvider);
    return Column(
      children: [
        SwitchListTile(
          key: const ValueKey('translate-read'),
          secondary: const Icon(Icons.translate),
          title: Text(l10n.clangTrRead),
          subtitle: Text(l10n.clangTrReadDetail),
          value: setup.reads,
          onChanged: (on) => choices.setReads(on: on),
        ),
        if (setup.reads)
          ChoiceTile<String>(
            key: const ValueKey('translate-to'),
            title: l10n.clangTrTo,
            indent: true,
            value: setup.readIn ?? '',
            choices: {
              '': l10n.clangTrToApp,
              for (final MapEntry(key: code, value: name)
                  in languageNames.entries)
                if (translator.supports(code)) code: name,
            },
            onChanged: (code) => choices.setReadIn(code.isEmpty ? null : code),
          ),
        SwitchListTile(
          key: const ValueKey('translate-write'),
          secondary: const Icon(Icons.edit_note),
          title: Text(l10n.clangTrWrite),
          subtitle: Text(l10n.clangTrWriteDetail),
          value: setup.writes,
          onChanged: (on) => choices.setWrites(on: on),
        ),
      ],
    );
  }
}
