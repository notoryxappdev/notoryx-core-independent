import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/connection.dart';
import '../app/gifs.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import 'gif_view.dart';
import '../app/demo_mode.dart';

/// Helps someone find a GIF and check it. Returns the message that sends it,
/// or null if they left without one. GIFs have to be on for the check, so
/// that comes first.
Future<String?> pickGif(BuildContext context, WidgetRef ref) async {
  final setting = await ref.read(storeProvider).setting(showGifsSetting);
  if (!context.mounted) return null;
  if (setting != '1' && !await askToShowGifs(context, ref)) return null;
  if (!context.mounted) return null;
  final id = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _GifSheet(),
  );
  return id == null ? null : gifText(id);
}

class _GifSheet extends StatefulWidget {
  const _GifSheet();

  @override
  State<_GifSheet> createState() => _GifSheetState();
}

class _GifSheetState extends State<_GifSheet> {
  final _link = TextEditingController();
  Timer? _pause;

  /// Whether typing has stopped for a moment. Until then half a link could
  /// pass for a wrong one, and half an id for a whole one.
  bool _settled = false;

  /// Whether to load a GIF given by its id alone.
  bool _showAnyway = false;
  bool _siteFailed = false;

  @override
  void dispose() {
    _pause?.cancel();
    _link.dispose();
    super.dispose();
  }

  void _changed() {
    _pause?.cancel();
    setState(() {
      _settled = false;
      _showAnyway = false;
    });
    _pause = Timer(
      const Duration(milliseconds: 500),
      () => setState(() => _settled = true),
    );
  }

  Future<void> _paste() async {
    final copied = await Clipboard.getData(Clipboard.kTextPlain);
    final text = copied?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _link.text = text;
    _changed();
  }

  Future<void> _openSite() async {
    var opened = false;
    if (inDemo(context)) return setState(() => _siteFailed = true);
    try {
      opened = await launchUrl(
        Uri.https('giphy.com'),
        mode: LaunchMode.externalApplication,
      );
    } on Object {
      opened = false;
    }
    if (mounted) setState(() => _siteFailed = !opened);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final type = Theme.of(context).textTheme;
    final text = _link.text.trim();
    final id = gifIdFromLink(text);
    final wrong = !_settled || id != null || text.isEmpty
        ? null
        : text.contains('gph.is/')
        ? l10n.gifShortLink
        : l10n.gifNotALink;
    // "Use it" sits below the scrolling part, so the keyboard never hides it.
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Gap.md,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(l10n.gifSendTitle, style: type.titleMedium),
                    ),
                    Text(l10n.gifHow),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.open_in_new),
                      label: Text(l10n.gifOpenSite),
                      onPressed: _openSite,
                    ),
                    if (_siteFailed) Text(l10n.coverageOpenFailed('giphy.com')),
                    TextField(
                      key: const ValueKey('gif-link'),
                      controller: _link,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      onChanged: (_) => _changed(),
                      decoration: InputDecoration(
                        labelText: l10n.gifLinkLabel,
                        errorText: wrong,
                        errorMaxLines: 8,
                        suffixIcon: IconButton(
                          tooltip: l10n.paste,
                          icon: const Icon(Icons.content_paste),
                          onPressed: _paste,
                        ),
                      ),
                    ),
                    if (_settled && id != null)
                      // A single word could be a password pasted by mistake,
                      // so GIPHY isn't asked for it unless the person says so.
                      if (text == id && !_showAnyway)
                        TextButton(
                          onPressed: () => setState(() => _showAnyway = true),
                          child: Text(l10n.showPreview),
                        )
                      else
                        GifView(id: id),
                    Text(l10n.gifReach, style: type.bodySmall),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Gap.lg),
              child: FilledButton(
                key: const ValueKey('gif-use'),
                onPressed: id == null ? null : () => Navigator.pop(context, id),
                child: Text(l10n.gifUse),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
