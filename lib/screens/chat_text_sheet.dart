import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/busy_channels.dart' show RadioChat;
import '../app/chat_translation.dart';
import '../app/compression.dart';
import '../app/connection.dart';
import '../app/language.dart';
import '../app/short_letters.dart';
import '../app/translate.dart';
import '../l10n/l10n.dart';
import 'message_options_screen.dart';

/// Languages of the app that are written in Cyrillic.
const _cyrillicLanguages = {'bg', 'ru', 'uk'};

/// Whether a chat with [typed] in its box has more choices about its text
/// than compression. Without, the button just switches that.
bool hasTextChoices(WidgetRef ref, String? mark, String typed) =>
    mark != null &&
    (ref.read(translatorProvider) != null || _offersShort(ref, mark, typed));

bool _offersShort(WidgetRef ref, String mark, String typed) =>
    _cyrillicLanguages.contains(
      ref.read(appL10nProvider).localeName.split('_').first,
    ) ||
    hasCyrillic(typed) ||
    ref.read(shortLettersProvider(mark));

/// Opens what a chat does with the text of its messages: compression, short
/// Cyrillic letters and translation.
Future<void> showChatTextSheet(
  BuildContext context,
  WidgetRef ref, {
  required RadioChat chat,
  required String mark,
  required String typed,
}) {
  final offersShort = _offersShort(ref, mark, typed);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) =>
        _ChatTextSheet(chat: chat, mark: mark, offersShort: offersShort),
  );
}

class _ChatTextSheet extends ConsumerWidget {
  const _ChatTextSheet({
    required this.chat,
    required this.mark,
    required this.offersShort,
  });

  final RadioChat chat;
  final String mark;
  final bool offersShort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final store = ref.read(storeProvider);
    final setup = ref.watch(translationSetupProvider).value;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          SwitchListTile(
            key: const ValueKey('chat-compress'),
            title: Text(l10n.compressionOff),
            subtitle: Text(l10n.clangCompressDetail),
            value:
                ref
                    .watch(compressedThreadsProvider(chat.radioKey))
                    .value
                    ?.contains(chat.thread) ??
                false,
            onChanged: (on) =>
                unawaited(setCompressed(store, chat.radioKey, chat.thread, on)),
          ),
          if (offersShort)
            SwitchListTile(
              key: const ValueKey('chat-short-letters'),
              title: Text(l10n.clangSwap),
              subtitle: Text(l10n.clangSwapDetail),
              value: ref.watch(shortLettersProvider(mark)),
              onChanged: (on) =>
                  unawaited(setShortLetters(store, mark, on: on)),
            ),
          if (ref.watch(translatorProvider) != null) ...[
            if (setup?.reads ?? false)
              SwitchListTile(
                key: const ValueKey('chat-translate'),
                title: Text(l10n.clangTrHere),
                value: !setup!.notIn.contains(mark),
                onChanged: (on) => unawaited(
                  ref.read(translationChoicesProvider).setReadsIn(mark, on: on),
                ),
              ),
            ListTile(
              key: const ValueKey('chat-translation-options'),
              title: Text(l10n.clangTr),
              subtitle: Text(l10n.clangTrOptions),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                final navigator = Navigator.of(context)..pop();
                unawaited(
                  navigator.push(
                    MaterialPageRoute<void>(
                      builder: (_) => const MessageOptionsScreen(),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
