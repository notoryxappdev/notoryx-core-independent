import 'package:flutter/material.dart';

/// While this is shown, Back calls [onBack] instead of leaving the page.
///
/// It puts a step in the history of the page it is on, so
/// `ModalRoute.willHandlePopInternally` says when there is something to
/// close first.
class BackCloses extends StatefulWidget {
  const BackCloses({required this.onBack, required this.child, super.key});

  final VoidCallback onBack;
  final Widget child;

  @override
  State<BackCloses> createState() => _BackClosesState();
}

class _BackClosesState extends State<BackCloses> {
  LocalHistoryEntry? _step;

  @override
  void initState() {
    super.initState();
    // The page can't change while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _step = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          if (_step == null) return;
          _step = null;
          widget.onBack();
        },
      );
      ModalRoute.of(context)?.addLocalHistoryEntry(_step!);
    });
  }

  @override
  void dispose() {
    final step = _step;
    _step = null;
    step?.remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
