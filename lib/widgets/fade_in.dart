import 'package:flutter/material.dart';

/// Lets [child] come up softly the first time it shows [id], when it is
/// [fresh]. Not when the phone asks for less motion.
class FadeIn extends StatefulWidget {
  const FadeIn({
    required this.id,
    required this.fresh,
    required this.child,
    super.key,
  });

  /// What is shown. A list can give this place to something else.
  final Object id;
  final bool fresh;
  final Widget child;

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  late final _seen = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  Object? _shown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _look();
  }

  @override
  void didUpdateWidget(FadeIn old) {
    super.didUpdateWidget(old);
    _look();
  }

  void _look() {
    if (_shown == widget.id) return;
    _shown = widget.id;
    if (widget.fresh && !MediaQuery.disableAnimationsOf(context)) {
      _seen.forward(from: 0);
    } else {
      _seen.value = 1;
    }
  }

  @override
  void dispose() {
    _seen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _seen,
    alwaysIncludeSemantics: true,
    child: widget.child,
  );
}
