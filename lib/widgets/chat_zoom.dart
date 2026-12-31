import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/appearance.dart';
import '../l10n/l10n.dart';

/// Takes two fingers for itself, so that a list below doesn't scroll and
/// nothing opens while they move. One finger does what it always did.
class _TwoFingers extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    // This finger isn't in the count yet.
    if (pointerCount >= 1) resolve(GestureDisposition.accepted);
  }
}

/// Lets two fingers on [child], or a pinch on a touchpad, change the size
/// of chat text. A small button does the same with taps, a mouse, a
/// keyboard or a screen reader.
class ChatZoom extends ConsumerStatefulWidget {
  const ChatZoom({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ChatZoom> createState() => _ChatZoomState();
}

class _ChatZoomState extends ConsumerState<ChatZoom> {
  /// The size when two fingers came down. Null while there aren't two.
  double? _from;
  bool _open = false;

  AppearanceNotifier get _look => ref.read(appearanceProvider.notifier);

  void _start(ScaleStartDetails d) => _from = d.pointerCount < 2
      ? null
      : ref.read(appearanceProvider).chatScale;

  void _update(ScaleUpdateDetails d) {
    if (_from case final from? when d.pointerCount >= 2) {
      _look.tryChatScale(from * d.scale);
    }
  }

  void _end(ScaleEndDetails d) {
    if (_from == null) return;
    _from = null;
    _look.setChatScale(ref.read(appearanceProvider).chatScale);
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: RawGestureDetector(
          gestures: {
            _TwoFingers: GestureRecognizerFactoryWithHandlers<_TwoFingers>(
              _TwoFingers.new,
              (r) => r
                ..onStart = _start
                ..onUpdate = _update
                ..onEnd = _end,
            ),
          },
          excludeFromSemantics: true,
          child: widget.child,
        ),
      ),
      PositionedDirectional(
        top: 4,
        end: 4,
        child: _open
            ? _ZoomBar(onClose: () => setState(() => _open = false))
            : IconButton.filledTonal(
                key: const ValueKey('zoom-open'),
                tooltip: context.l10n.zoomOpen,
                icon: const Icon(Icons.text_fields, size: 20),
                onPressed: () => setState(() => _open = true),
              ),
      ),
    ],
  );
}

class _ZoomBar extends ConsumerWidget {
  const _ZoomBar({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scale = ref.watch(appearanceProvider.select((a) => a.chatScale));
    final look = ref.read(appearanceProvider.notifier);
    final percent = (scale * 100).round();
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(24),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const ValueKey('zoom-smaller'),
            tooltip: l10n.zoomSmaller,
            icon: const Icon(Icons.text_decrease),
            onPressed: scale <= chatScaleMin
                ? null
                : () => look.setChatScale(scale - chatScaleStep),
          ),
          Semantics(
            liveRegion: true,
            label: l10n.percentSpoken(percent),
            excludeSemantics: true,
            child: Text('$percent%'),
          ),
          IconButton(
            key: const ValueKey('zoom-larger'),
            tooltip: l10n.zoomLarger,
            icon: const Icon(Icons.text_increase),
            onPressed: scale >= chatScaleMax
                ? null
                : () => look.setChatScale(scale + chatScaleStep),
          ),
          IconButton(
            key: const ValueKey('zoom-normal'),
            tooltip: l10n.zoomNormal,
            icon: const Icon(Icons.restart_alt),
            onPressed: scale == 1 ? null : () => look.setChatScale(1),
          ),
          IconButton(
            key: const ValueKey('zoom-close'),
            tooltip: l10n.zoomClose,
            icon: const Icon(Icons.close),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}
