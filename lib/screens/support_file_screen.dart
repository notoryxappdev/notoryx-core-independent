import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/cover_mode.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/support_file.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/notice.dart';
import 'pin_pad.dart';

/// Shows the support file to read first, then lets the person save or copy
/// it. The app sends it nowhere.
class SupportFileScreen extends ConsumerStatefulWidget {
  const SupportFileScreen({super.key});

  @override
  ConsumerState<SupportFileScreen> createState() => _SupportFileScreenState();
}

class _SupportFileScreenState extends ConsumerState<SupportFileScreen> {
  bool _saving = false;

  /// Stays on the page: a notice at the bottom is easily missed.
  bool _failed = false;

  Future<void> _save(String text, [ShareFrom? share]) async {
    final done = context.l10n.teamSaved;
    final day = ref
        .read(safetyClockProvider)()
        .toLocal()
        .toIso8601String()
        .substring(0, 10);
    setState(() {
      _saving = true;
      _failed = false;
    });
    var saved = false;
    var failed = false;
    try {
      final save = ref.read(supportFileSaverProvider);
      saved =
          await handOver(
            share,
            (name, _) => save(name, text),
            'notoryx-support-$day.txt',
            utf8.encode(text),
          ) ??
          false;
    } on Object {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failed = failed;
    });
    if (saved) showNotice(context, done);
  }

  Future<void> _copy(String text) async {
    final l10n = context.l10n;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) showNotice(context, l10n.sarneg_copied);
    } on Object {
      if (mounted) showNotice(context, l10n.diagFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    // It holds the history of the connection.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final file = ref.watch(supportFileProvider);
    final text = file.value;
    final lines = text?.trimRight().split('\n') ?? const <String>[];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.diagFile)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: text == null
                ? Center(
                    child: file.hasError
                        ? Text(l10n.diagFailed)
                        : const CircularProgressIndicator(),
                  )
                : SelectionArea(
                    child: ListView.builder(
                      padding: const EdgeInsets.all(Gap.lg),
                      itemCount: lines.length + 1,
                      itemBuilder: (_, i) => i == 0
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: Gap.lg),
                              child: Text(l10n.diagFileIntro),
                            )
                          : Text(
                              lines[i - 1],
                              // The file is in English, read from the left.
                              textDirection: TextDirection.ltr,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                              ),
                            ),
                    ),
                  ),
          ),
          if (_failed)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, 0),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  l10n.diagFileFailed,
                  key: const ValueKey('support-failed'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(Gap.lg),
              child: Wrap(
                spacing: Gap.sm,
                runSpacing: Gap.sm,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('support-save'),
                    onPressed: text == null || _saving
                        ? null
                        : () => unawaited(_save(text)),
                    icon: const Icon(Icons.save_alt),
                    label: Text(l10n.diagFileSave),
                  ),
                  ShareButton(
                    key: const ValueKey('support-share'),
                    onShare: text == null || _saving
                        ? null
                        : (from) => _save(text, from),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('support-copy'),
                    onPressed: text == null
                        ? null
                        : () => unawaited(_copy(text)),
                    icon: const Icon(Icons.copy),
                    label: Text(l10n.sarneg_copy),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
