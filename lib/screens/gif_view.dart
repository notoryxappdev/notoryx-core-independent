import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/gifs.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

/// The switch for showing GIFs, with who learns what from it.
class GifTile extends ConsumerWidget {
  const GifTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SwitchListTile(
    key: const ValueKey('show-gifs'),
    secondary: const Icon(Icons.gif_box_outlined),
    title: Text(context.l10n.gifShow),
    subtitle: Text(context.l10n.gifTileDetail),
    value: ref.watch(showGifsProvider).value ?? false,
    onChanged: (on) => setShowGifs(ref.read(storeProvider), on: on),
  );
}

/// Explains what showing GIFs sends to whom, and turns it on if the person
/// agrees. Returns whether they did.
Future<bool> askToShowGifs(BuildContext context, WidgetRef ref) async {
  final l10n = context.l10n;
  final store = ref.read(storeProvider);
  final agreed = await showDialog<bool>(
    // The app's own colours: from inside a chat bubble it would take the
    // bubble's, which can't be read on a dialog.
    context: Navigator.of(context, rootNavigator: true).context,
    builder: (context) => AlertDialog(
      title: Text(l10n.gifAskTitle),
      content: SingleChildScrollView(child: Text(l10n.gifAskBody)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.notNow),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.sntTurnOn),
        ),
      ],
    ),
  );
  if (agreed != true) return false;
  await setShowGifs(store, on: true);
  return true;
}

/// A GIF from a message. Until GIFs are turned on it's a small card that
/// offers to, and nothing is asked of GIPHY.
class GifView extends ConsumerWidget {
  const GifView({super.key, required this.id});

  final String id;

  /// Kept clear from the start, so nothing moves when the picture arrives.
  static const _size = Size(240, 160);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final ground = theme.colorScheme.surfaceContainer;
    final corners = BorderRadius.circular(12);
    // The accent colour is too faint here inside some themes' bubbles.
    final button = TextButton.styleFrom(
      foregroundColor: theme.colorScheme.onSurface,
      side: BorderSide(color: theme.colorScheme.outline),
    );
    if (!(ref.watch(showGifsProvider).value ?? false)) {
      return Material(
        color: ground,
        borderRadius: corners,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: Gap.md, end: Gap.xs),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Gap.sm,
            children: [
              const Icon(Icons.gif_box_outlined),
              Text(l10n.gifNotLoaded),
              TextButton(
                style: button,
                onPressed: () => askToShowGifs(context, ref),
                child: Text(l10n.gifShow),
              ),
            ],
          ),
        ),
      );
    }

    final gif = ref.watch(gifProvider(id));
    final failed = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l10n.gifFailed, textAlign: TextAlign.center),
        TextButton(
          style: button,
          onPressed: () => ref.invalidate(gifProvider(id)),
          child: Text(l10n.gifTryAgain),
        ),
      ],
    );
    return SizedBox(
      width: _size.width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            color: ground,
            borderRadius: corners,
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: _size.height),
              child: Center(
                child: switch (gif) {
                  AsyncValue(isLoading: true) => Text(l10n.gifLoading),
                  AsyncValue(value: final picture?) => _Picture(
                    key: ValueKey(id),
                    picture,
                    height: _size.height,
                    broken: failed,
                  ),
                  _ => failed,
                },
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(l10n.gifPoweredBy, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

/// The picture itself, moving. On a phone with animations turned off it
/// stays still, with a button to play it.
class _Picture extends StatefulWidget {
  const _Picture(
    this.bytes, {
    super.key,
    required this.height,
    required this.broken,
  });

  final Uint8List bytes;
  final double height;

  /// Shown instead when [bytes] turn out not to be a picture.
  final Widget broken;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  bool _playing = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final still = MediaQuery.disableAnimationsOf(context);
    return MediaQuery(
      // Images stop moving while this is on.
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: still && !_playing),
      child: Image.memory(
        widget.bytes,
        width: double.infinity,
        height: widget.height,
        fit: BoxFit.contain,
        semanticLabel: l10n.gifSpoken,
        errorBuilder: (_, _, _) => widget.broken,
        frameBuilder: (_, picture, frame, _) => Stack(
          alignment: AlignmentDirectional.bottomEnd,
          children: [
            picture,
            if (still && frame != null)
              IconButton.filledTonal(
                tooltip: _playing ? l10n.pauseAction : l10n.gifPlay,
                icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                onPressed: () => setState(() => _playing = !_playing),
              ),
          ],
        ),
      ),
    );
  }
}
