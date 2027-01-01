import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/chat_mark.dart';
import '../app/chat_translation.dart';
import '../app/translate.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart' show TextType;
import '../widgets/choice_tile.dart';
import '../widgets/notice.dart';
import 'sarneg/sarneg.dart' show isSarnegMessage;

/// Asks whether to download the languages [codes].
Future<bool> askForLanguages(BuildContext context, List<String> codes) async {
  final l10n = context.l10n;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(l10n.downloadModelsTitle),
      content: Text(
        l10n.downloadModelsBody(codes.map((c) => c.toUpperCase()).join(', ')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.download),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Downloads the languages [codes], which the person has agreed to.
Future<void> _fetch(
  WidgetRef ref,
  MessageTranslator translator,
  List<String> codes,
) async {
  final fetched = ref.read(languagesFetchedProvider.notifier);
  for (final code in codes) {
    if (!await translator.download(code)) throw StateError('download');
  }
  fetched.add();
}

/// The translation of an incoming [message] in the chat on screen, under
/// the original. Takes no room when there is none.
class TranslationUnder extends ConsumerWidget {
  const TranslationUnder({required this.message, super.key});

  final Message message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (message.outgoing || message.textType == TextType.cliData.value) {
      return const SizedBox.shrink();
    }
    final mark = ref.watch(
      chatMarkProvider((radioKey: message.radioKey, thread: message.thread)),
    );
    if (!ref.watch(translatesChatProvider(mark))) {
      return const SizedBox.shrink();
    }
    final text = isSarnegMessage(message.body)
        ? null
        : worthTranslating(message.body);
    if (text == null) return const SizedBox.shrink();
    final ask = shownTranslationProvider((id: message.id, text: text));
    ref.listen(ask, (_, next) {
      // While it is tried again it still has what came before.
      if (next.value case final NeedsDownload needs when !next.isLoading) {
        ref.read(missingLanguagesProvider.notifier).add(mark!, needs);
      }
    });
    final result = ref.watch(ask).value;
    if (result is! Translated) return const SizedBox.shrink();
    final l10n = context.l10n;
    final small = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  l10n.clangTrFrom(languageName(result.from)),
                  style: small.labelSmall,
                ),
              ),
              IconButton(
                tooltip: l10n.clangTrCopy,
                icon: const Icon(Icons.copy, size: 16),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: result.text));
                  if (context.mounted) showNotice(context, l10n.textCopied);
                },
              ),
            ],
          ),
          Text(result.text, style: small.bodySmall),
        ],
      ),
    );
  }
}

/// Offers to download a language that messages in the chat with [mark] are
/// in. One at a time, and never again for one that was declined.
class LanguageOffer extends ConsumerStatefulWidget {
  const LanguageOffer({required this.mark, super.key});

  final String? mark;

  @override
  ConsumerState<LanguageOffer> createState() => _LanguageOfferState();
}

class _LanguageOfferState extends ConsumerState<LanguageOffer> {
  bool _busy = false;

  Future<void> _download(List<String> codes) async {
    final translator = ref.read(translatorProvider);
    if (translator == null || !await askForLanguages(context, codes)) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      await _fetch(ref, translator, codes);
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.translationFailed)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mark = widget.mark;
    if (!ref.watch(translatesChatProvider(mark))) {
      return const SizedBox.shrink();
    }
    final declined =
        ref.watch(translationSetupProvider).value?.declined ?? const [];
    final missing = ref
        .watch(missingLanguagesProvider)
        .entries
        .where((e) => e.key.chat == mark && !declined.contains(e.key.from))
        .firstOrNull;
    if (missing == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    return ConstrainedBox(
      key: const ValueKey('language-offer'),
      // With large text it scrolls, so the chat keeps its room.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height / 5,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.clangTrOffer(languageName(missing.key.from)),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => ref
                            .read(translationChoicesProvider)
                            .decline(missing.key.from),
                  child: Text(l10n.clangTrNotNow),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _download(missing.value),
                  child: Text(l10n.download),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Above the message box: translates what is in it, and puts the result
/// there to check and change. The original stays below it with a way back.
/// Nothing is ever sent from here.
class TranslateStrip extends ConsumerStatefulWidget {
  const TranslateStrip({
    required this.controller,
    required this.mark,
    required this.fits,
    super.key,
  });

  final TextEditingController controller;

  /// The chat it is for.
  final String? mark;

  /// Whether this text, as it would go out, fits in one message.
  final Future<bool> Function(String text) fits;

  @override
  ConsumerState<TranslateStrip> createState() => _TranslateStripState();
}

class _TranslateStripState extends ConsumerState<TranslateStrip> {
  bool _busy = false;

  /// What was in the box before its translation.
  String? _original;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    // Sent or cleared.
    if (_original != null && widget.controller.text.trim().isEmpty) {
      setState(() => _original = null);
    }
  }

  void _put(String text) => widget.controller.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  Future<void> _pick(MessageTranslator translator, String? now) async {
    final picked = await pickChoice<String>(
      context,
      title: context.l10n.clangTrPick,
      value: now,
      choices: {
        for (final MapEntry(key: code, value: name) in languageNames.entries)
          if (translator.supports(code)) code: name,
      },
    );
    if (picked == null || !mounted) return;
    await ref.read(translationChoicesProvider).setWriteIn(widget.mark!, picked);
    if (mounted) await _translate(translator, picked);
  }

  Future<void> _translate(MessageTranslator translator, String to) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    final before = widget.controller.text;
    final text = before.trim();
    if (_busy || !canTranslateOwn(text)) return;
    setState(() => _busy = true);
    try {
      // A short text can leave the language open. Most write in the app's.
      final from =
          await translator.detect(text) ?? l10n.localeName.split('_').first;
      final plan = await planTranslation(translator, from: from, to: to);
      if (!mounted) return;
      switch (plan) {
        case AlreadyInLanguage():
          return say(l10n.clangTrSame(languageName(to)));
        case Unsupported():
          return say(l10n.cantTranslate);
        case NeedsModels(:final codes):
          if (!await askForLanguages(context, codes) || !mounted) return;
          say(l10n.translating);
          await _fetch(ref, translator, codes);
        case Ready():
          break;
      }
      final result = (await translateKeeping(
        translator,
        text,
        from: from,
        to: to,
      )).trim();
      // Whoever wrote on in the meantime keeps what they wrote.
      if (!mounted || widget.controller.text != before) return;
      if (result.isEmpty) return say(l10n.translationFailed);
      _put(result);
      setState(() => _original = before);
      if (!await widget.fits(result) && mounted) say(l10n.clangTrTooLong);
    } on Object {
      if (mounted) say(l10n.translationFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final translator = ref.watch(translatorProvider);
    final mark = widget.mark;
    final setup = ref.watch(translationSetupProvider).value;
    if (translator == null || mark == null || !(setup?.writes ?? false)) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final to = setup!.writeIn[mark];
    if (_original case final original?) {
      return Padding(
        key: const ValueKey('translated-from'),
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                l10n.clangTrOriginal(original),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            TextButton(
              onPressed: () {
                _put(original);
                setState(() => _original = null);
              },
              child: Text(l10n.undo),
            ),
          ],
        ),
      );
    }
    return ValueListenableBuilder(
      valueListenable: widget.controller,
      builder: (context, value, _) => !canTranslateOwn(value.text.trim())
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Flexible(
                    child: TextButton.icon(
                      key: const ValueKey('translate-box'),
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              to == null
                                  ? _pick(translator, null)
                                  : _translate(translator, to),
                            ),
                      icon: const Icon(Icons.translate),
                      label: Text(
                        _busy
                            ? l10n.translating
                            : to == null
                            ? l10n.translate
                            : l10n.clangTrButton(languageName(to)),
                      ),
                    ),
                  ),
                  if (to != null)
                    IconButton(
                      tooltip: l10n.clangTrPick,
                      onPressed: _busy
                          ? null
                          : () => unawaited(_pick(translator, to)),
                      icon: const Icon(Icons.arrow_drop_down),
                    ),
                ],
              ),
            ),
    );
  }
}
