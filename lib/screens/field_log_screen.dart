import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/field_log.dart';
import '../app/notifications.dart';
import '../l10n/l10n.dart';

/// Everything sent and received, across every chat, newest first, with a
/// button to copy it as a record of the trip.
class FieldLogScreen extends ConsumerStatefulWidget {
  const FieldLogScreen({required this.radioKey, super.key});

  final String radioKey;

  @override
  ConsumerState<FieldLogScreen> createState() => _FieldLogScreenState();
}

class _FieldLogScreenState extends ConsumerState<FieldLogScreen> {
  FieldLogRange _range = FieldLogRange.today;
  late Future<List<String>> _lines = _load();

  Future<List<String>> _load() async {
    if (ref.read(coverModeProvider)) return const [];
    final store = ref.read(storeProvider);
    final span = _range.span;
    final messages = await store.fieldLog(
      widget.radioKey,
      since: span == null ? null : DateTime.now().subtract(span),
    );
    final titles = <String, String>{};
    return [
      for (final m in messages)
        fieldLogLine(
          m,
          titles[m.thread] ??= (await chatLinkFor(
            store,
            widget.radioKey,
            m.thread,
          )).title,
        ),
    ];
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final lines = await _lines;
    await Clipboard.setData(ClipboardData(text: lines.reversed.join('\n')));
    messenger.showSnackBar(SnackBar(content: Text(l10n.fieldLogCopied)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.l10n.fieldLog),
      actions: [
        IconButton(
          tooltip: context.l10n.copyLog,
          icon: const Icon(Icons.copy),
          onPressed: _copy,
        ),
        ShareIconButton(
          key: const ValueKey('field-log-share'),
          onShare: (_) async {
            final lines = await _lines;
            if (!context.mounted) return;
            await shareText(context, ref, lines.reversed.join('\n'));
          },
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<FieldLogRange>(
            segments: [
              for (final r in FieldLogRange.values)
                ButtonSegment(value: r, label: Text(r.label(context.l10n))),
            ],
            selected: {_range},
            onSelectionChanged: (v) => setState(() {
              _range = v.first;
              _lines = _load();
            }),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<String>>(
            future: _lines,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(context.l10n.couldnTReadTheLog));
              }
              final lines = snapshot.data;
              if (lines == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (lines.isEmpty) {
                return Center(child: Text(context.l10n.nothingInThisPeriod));
              }
              return ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: lines.length,
                separatorBuilder: (_, _) => const Divider(height: 16),
                itemBuilder: (_, i) => SelectableText(lines[i]),
              );
            },
          ),
        ),
      ],
    ),
  );
}
