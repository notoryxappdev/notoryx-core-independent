import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/link_preview.dart';
import '../l10n/l10n.dart';
import 'notice.dart';
import '../app/demo_mode.dart';

/// Opens a page in the browser, and says whether that worked.
final pageOpenerProvider = Provider<Future<bool> Function(Uri page)>(
  (ref) => (page) async {
    if (ref.read(demoModeProvider)) return false;
    try {
      return await launchUrl(page, mode: LaunchMode.externalApplication);
    } on Object {
      return false;
    }
  },
);

/// Opens [link] in the browser once the person has seen where it goes.
Future<void> askToOpenLink(
  BuildContext context,
  WidgetRef ref,
  String link,
) async {
  final page = Uri.tryParse(link);
  if (page == null) return;
  final l10n = context.l10n;
  final open = ref.read(pageOpenerProvider);
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(l10n.openLinkTitle),
      // As the browser will read it, so letters that only look like others
      // show up.
      content: Text('$page'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.open),
        ),
      ],
    ),
  );
  if (sure != true) return;
  if (!await open(page) && context.mounted) {
    showNotice(context, l10n.openLinkFailed);
  }
}

/// [text] with its web links to tap.
class LinkedText extends ConsumerStatefulWidget {
  const LinkedText(this.text, {super.key});

  final String text;

  @override
  ConsumerState<LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends ConsumerState<LinkedText> {
  late List<({int start, String link})> _links;
  final _taps = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(LinkedText old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    _forget();
    _find();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
  }

  void _find() {
    _links = webLinks(widget.text);
    for (final (start: _, :link) in _links) {
      _taps.add(
        TapGestureRecognizer()..onTap = () => askToOpenLink(context, ref, link),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    if (_links.isEmpty) return Text(text);
    final spans = <InlineSpan>[];
    var at = 0;
    for (final (i, (:start, :link)) in _links.indexed) {
      spans
        ..add(TextSpan(text: text.substring(at, start)))
        ..add(
          TextSpan(
            text: link,
            recognizer: _taps[i],
            style: const TextStyle(
              decoration: TextDecoration.underline,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      at = start + link.length;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(TextSpan(children: spans));
  }
}
