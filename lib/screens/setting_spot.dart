import 'dart:async';

import 'package:flutter/material.dart';

/// Opens a settings page at one row: scrolls to the row called [title] and
/// draws a line round it for a moment. The page itself needs no change. If
/// the row isn't there, the page opens at the top as usual.
class SettingSpot extends StatefulWidget {
  const SettingSpot({super.key, required this.title, required this.child});

  /// The row's title, in the app's language.
  final String title;
  final Widget child;

  @override
  State<SettingSpot> createState() => _SettingSpotState();
}

class _SettingSpotState extends State<SettingSpot> {
  /// How long the line stays, and how long a page that is still loading is
  /// waited for.
  static const _showFor = Duration(seconds: 2);
  static const _tryEvery = Duration(milliseconds: 150);
  static const _tries = 6;

  Timer? _timer;
  int _tried = 0;
  Rect? _found;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// The row's title on the page, and the list it is in. Long lists only
  /// build what is on screen, so the title may not be there yet.
  ({Element? title, ScrollableState? list}) _search() {
    Element? title;
    ScrollableState? list;
    void visit(Element e) {
      if (title != null || e.widget is AppBar) return;
      if (e.widget case Text(:final data) when data == widget.title) {
        title = e;
        return;
      }
      if (list == null &&
          e is StatefulElement &&
          e.state is ScrollableState &&
          (e.state as ScrollableState).position.axis == Axis.vertical) {
        list = e.state as ScrollableState;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return (title: title, list: list);
  }

  Future<void> _look() async {
    while (mounted) {
      final (:title, :list) = _search();
      if (title != null) {
        // Three tenths down leaves the heading above it in view.
        await Scrollable.ensureVisible(title, alignment: 0.3);
        if (mounted) _show();
        return;
      }
      final at = list?.position;
      if (at == null ||
          !at.hasContentDimensions ||
          at.pixels >= at.maxScrollExtent) {
        break;
      }
      at.jumpTo(
        (at.pixels + at.viewportDimension * 0.8).clamp(0, at.maxScrollExtent),
      );
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    // Not there, or not loaded yet: back to the top, and look again.
    final at = _search().list?.position;
    if (at != null && at.pixels > 0) at.jumpTo(0);
    if (++_tried < _tries) _timer = Timer(_tryEvery, _look);
  }

  /// Draws the line, and keeps it on the row for a while: something above it
  /// may still be loading and push it down.
  void _show() {
    var left = _showFor.inMilliseconds ~/ _tryEvery.inMilliseconds;
    _follow(bringBack: false);
    _timer = Timer.periodic(_tryEvery, (timer) {
      if (--left <= 0) {
        timer.cancel();
        setState(() => _found = null);
      } else {
        _follow(bringBack: left > 6);
      }
    });
  }

  /// Puts the line where the row is now. With [bringBack], a row pushed off
  /// the screen is scrolled to again.
  void _follow({required bool bringBack}) {
    final title = _search().title;
    if (title == null) return;
    // The whole row where there is one, or else just its title.
    Element row = title;
    title.visitAncestorElements((e) {
      if (e.widget is ListTile) row = e;
      return e.widget is! ListTile && e.widget is! SettingSpot;
    });
    final box = row.renderObject;
    final here = context.findRenderObject();
    if (box is! RenderBox || !box.attached || here is! RenderBox) return;
    final at = box.localToGlobal(Offset.zero, ancestor: here) & box.size;
    if (bringBack && (at.top < 0 || at.bottom > here.size.height)) {
      unawaited(Scrollable.ensureVisible(title, alignment: 0.3));
    }
    if (at != _found) setState(() => _found = at);
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      widget.child,
      if (_found case final rect?)
        Positioned.fromRect(
          rect: rect,
          child: IgnorePointer(
            child: DecoratedBox(
              key: const ValueKey('setting-spot'),
              decoration: BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
    ],
  );
}
