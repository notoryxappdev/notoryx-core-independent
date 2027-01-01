import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// How far a finger pulls a message before letting go replies to it.
const replyPull = 64.0;

/// A strip along both sides of the screen that stays with the system: the
/// Back gesture starts there.
const _sideStrip = 28.0;

/// One finger that pulls sideways. It leaves the sides of the screen to
/// Back, and a second finger to the text size.
class _Pull extends HorizontalDragGestureRecognizer {
  _Pull()
    : super(
        supportedDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
        },
      );

  double screen = 0;
  EdgeInsets strips = EdgeInsets.zero;
  bool _held = false;

  /// Whether the system took the finger away, as Back does.
  bool taken = false;

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerCancelEvent) taken = true;
    super.handleEvent(event);
  }

  @override
  bool isPointerAllowed(PointerEvent event) =>
      !_held &&
      event.position.dx >= strips.left &&
      event.position.dx <= screen - strips.right &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _held = true;
    taken = false;
    super.addAllowedPointer(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _held = false;
    super.didStopTrackingLastPointer(pointer);
  }
}

/// Lets a finger pull [child] sideways to reply, in reading direction. It
/// gives way with some resistance, a sign shows behind it, and a small buzz
/// says it went far enough. Does nothing without [onReply].
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({required this.onReply, required this.child, super.key});

  final VoidCallback? onReply;
  final Widget child;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  /// How far the finger is, in reading direction.
  double _pulled = 0;

  /// How far [SwipeToReply.child] is moved, from 0 to 1.
  late final _out = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );

  /// Whether the phone asks for less motion.
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
  }

  /// How far it moves at most.
  static const _reach = 44.0;

  bool get _far => _pulled >= replyPull;

  void _update(DragUpdateDetails d) {
    final way = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final wasFar = _far;
    _pulled += d.delta.dx * way;
    final part = (_pulled / replyPull).clamp(0.0, 1.0);
    _out.value = Curves.easeOut.transform(part);
    if (_far && !wasFar) HapticFeedback.lightImpact();
  }

  void _letGo({required bool reply}) {
    final far = _far;
    _pulled = 0;
    // Also called when the row goes while a finger is on it.
    if (_still) {
      _out.value = 0;
    } else if (_out.value > 0) {
      _out.reverse();
    }
    if (reply && far) widget.onReply?.call();
  }

  @override
  void dispose() {
    _out.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final system = MediaQuery.systemGestureInsetsOf(context);
    final screen = MediaQuery.sizeOf(context).width;
    final way = Directionality.of(context) == TextDirection.ltr ? 1.0 : -1.0;
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        if (widget.onReply != null)
          _Pull: GestureRecognizerFactoryWithHandlers<_Pull>(
            _Pull.new,
            (r) => r
              ..screen = screen
              ..strips = EdgeInsets.only(
                left: system.left > _sideStrip ? system.left : _sideStrip,
                right: system.right > _sideStrip ? system.right : _sideStrip,
              )
              // Counted from where the finger came down.
              ..dragStartBehavior = DragStartBehavior.down
              ..onStart = ((_) => _pulled = 0)
              ..onUpdate = _update
              ..onEnd = ((_) => _letGo(reply: !r.taken))
              ..onCancel = (() => _letGo(reply: false)),
          ),
      },
      child: AnimatedBuilder(
        animation: _out,
        child: widget.child,
        builder: (context, child) => Stack(
          children: [
            if (_out.value > 0)
              PositionedDirectional(
                start: 8,
                top: 0,
                bottom: 0,
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: _out.value,
                    child: Icon(
                      Icons.reply,
                      size: 24,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
            Transform.translate(
              offset: Offset(way * _reach * _out.value, 0),
              child: child,
            ),
          ],
        ),
      ),
    );
  }
}
