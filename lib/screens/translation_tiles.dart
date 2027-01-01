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
    final setup =
        ref.watch(translationSetupProvider).value ?? const TranslationSetup();
    final can = translator != null;
    final choices = ref.read(translationChoicesProvider);
    return Column(
      children: [
        SwitchListTile(
          key: const ValueKey('translate-read'),
          secondary: const Icon(Icons.translate),
          title: Text(l10n.clangTrRead),
          subtitle: Text(can ? l10n.clangTrReadDetail : l10n.clangTrNone),
          value: can && setup.reads,
          onChanged: can ? (on) => choices.setReads(on: on) : null,
        ),
        if (translator != null && setup.reads)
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
          subtitle: Text(can ? l10n.clangTrWriteDetail : l10n.clangTrNone),
          value: can && setup.writes,
          onChanged: can ? (on) => choices.setWrites(on: on) : null,
        ),
      ],
    );
  }
}
