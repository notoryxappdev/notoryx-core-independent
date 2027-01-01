import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/sharing.dart';
import '../l10n/l10n.dart';
import 'notice.dart';

/// A share that was asked for, and where on the screen. Made when the
/// button is pressed, since the page can be gone by the time the file is
/// ready.
class ShareFrom {
  ShareFrom.of(BuildContext context, WidgetRef ref)
    : _sharing = ref.read(sharingProvider),
      _anchor = _place(context);

  final Sharing _sharing;
  final Rect _anchor;

  static Rect _place(BuildContext context) {
    final box = context.findRenderObject();
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final middle = Rect.fromCenter(center: screen.center, width: 1, height: 1);
    if (box is! RenderBox || !box.hasSize) return middle;
    final place = (box.localToGlobal(Offset.zero) & box.size).intersect(screen);
    // An anchor off the screen or with no size makes an iPad refuse.
    return place.width > 0 && place.height > 0 ? place : middle;
  }

  Future<ShareOutcome> file(String name, Uint8List bytes) =>
      _sharing.file(name, bytes, anchor: _anchor);

  Future<ShareOutcome> text(String text) =>
      _sharing.text(text, anchor: _anchor);
}

/// Hands a finished file over: to the share sheet when [share] is given,
/// otherwise, or where there is no sheet, to [save].
///
/// Gives what [save] answered, or null when there is nothing to tell the
/// person because the share sheet already showed them how it went.
Future<bool?> handOver(
  ShareFrom? share,
  FileSaver save,
  String name,
  Uint8List bytes,
) async {
  if (share != null) {
    switch (await share.file(name, bytes)) {
      case ShareOutcome.shared ||
          ShareOutcome.cancelled ||
          ShareOutcome.refused:
        return null;
      case ShareOutcome.unavailable:
        break;
    }
  }
  return save(name, bytes);
}

/// Shares [text] and says so when that didn't work.
Future<void> shareText(BuildContext context, WidgetRef ref, String text) async {
  final failed = context.l10n.gshrFailed;
  var fine = false;
  try {
    fine =
        await ShareFrom.of(context, ref).text(text) != ShareOutcome.unavailable;
  } on Object {
    fine = false;
  }
  if (!fine && context.mounted) showNotice(context, failed);
}

/// What a share button does: it gets the place the sheet hangs on.
typedef OnShare = FutureOr<void> Function(ShareFrom from);

/// Shows [builder]'s button only where there is a share sheet.
class _Offered extends ConsumerWidget {
  const _Offered({required this.onShare, required this.builder});

  final OnShare? onShare;
  final Widget Function(BuildContext context, VoidCallback? onPressed) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(shareSheetProvider).exists) return const SizedBox.shrink();
    final onShare = this.onShare;
    return Builder(
      builder: (context) => builder(
        context,
        onShare == null ? null : () => onShare(ShareFrom.of(context, ref)),
      ),
    );
  }
}

/// Shares, as an icon for an app bar. [what] says what, for the tooltip.
class ShareIconButton extends StatelessWidget {
  const ShareIconButton({required this.onShare, this.what, super.key});

  /// Null while there is nothing to share.
  final OnShare? onShare;
  final String? what;

  @override
  Widget build(BuildContext context) => _Offered(
    onShare: onShare,
    builder: (context, onPressed) => IconButton(
      tooltip: what ?? context.l10n.gshrShare,
      icon: const Icon(Icons.share_outlined),
      onPressed: onPressed,
    ),
  );
}

/// Shares, as a button with words, beside one that saves.
class ShareButton extends StatelessWidget {
  const ShareButton({required this.onShare, this.label, super.key});

  /// Null while there is nothing to share.
  final OnShare? onShare;
  final String? label;

  @override
  Widget build(BuildContext context) => _Offered(
    onShare: onShare,
    builder: (context, onPressed) => OutlinedButton.icon(
      icon: const Icon(Icons.share_outlined),
      label: Text(label ?? context.l10n.gshrShare),
      onPressed: onPressed,
    ),
  );
}

/// Shares, as a row in a sheet or list.
class ShareTile extends StatelessWidget {
  const ShareTile({required this.onShare, this.title, super.key});

  /// Null while there is nothing to share.
  final OnShare? onShare;
  final String? title;

  @override
  Widget build(BuildContext context) => _Offered(
    onShare: onShare,
    builder: (context, onPressed) => ListTile(
      leading: const Icon(Icons.share_outlined),
      title: Text(title ?? context.l10n.gshrShare),
      enabled: onPressed != null,
      onTap: onPressed,
    ),
  );
}
