import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Up to this far from the newest message, a chat counts as being at the
/// bottom, and moves up for what comes in.
const _atBottom = 24.0;

/// Scrolls a chat: a reversed list, which starts at the bottom, with rows of
/// any height that are only built near the screen. Every row sits in a
/// [ChatSpot].
///
/// It keeps what is being read where it is when messages come or go below,
/// and it can go to a row that isn't built yet.
class ChatScrollController extends ScrollController {
  final _spots = <Object, _ChatSpotState>{};
  Map<Object, int> _places = const {};

  /// The row to keep in place in the next layout, and how far its lower edge
  /// is from the bottom of the view.
  ({Object row, double distance})? _anchor;
  int _corrections = 0;
  int _turn = 0;
  bool _moved = false;
  bool _below = false;
  bool _gone = false;

  /// Whether something came in below what is being read, or [goTo] left the
  /// newest messages behind, since the chat was last at the bottom.
  bool get leftBehind => _below;

  /// Tells which [rows] the list has from now on, the oldest first. Called
  /// while building, before the list is laid out with them.
  void showRows(List<Object> rows) {
    final last = rows.length - 1;
    if (hasClients && position.hasPixels && position.pixels > _atBottom) {
      _anchor ??= _lowestShown();
      _corrections = 0;
    }
    _places = {for (final (i, row) in rows.indexed) row: last - i};
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _anchor = null;
      if (!_moved || _gone) return;
      _moved = false;
      notifyListeners();
    });
  }

  @override
  void notifyListeners() {
    if (hasClients && position.hasPixels && position.pixels <= _atBottom) {
      _below = false;
    }
    super.notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ChatScrollPosition(
    controller: this,
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
  );

  /// The built rows, with where their lower edges are.
  Iterable<({Object row, RenderBox box, double at})> get _built sync* {
    for (final MapEntry(key: row, value: spot) in _spots.entries) {
      final box = spot._listChild;
      final data = box?.parentData;
      if (data is SliverMultiBoxAdaptorParentData && !data.keptAlive) {
        if (data.layoutOffset case final at?) {
          yield (row: row, box: box!, at: at);
        }
      }
    }
  }

  ({Object row, double distance})? _lowestShown() {
    ({Object row, double distance})? lowest;
    for (final (:row, :box, :at) in _built) {
      if (!box.hasSize || at + box.size.height <= position.pixels) continue;
      final distance = at - position.pixels;
      if (lowest == null || distance < lowest.distance) {
        lowest = (row: row, distance: distance);
      }
    }
    return lowest;
  }

  /// How far the view has to move, during layout, to keep the anchor where
  /// it was.
  double _correction() {
    final anchor = _anchor;
    if (anchor == null || _corrections >= 12) return 0;
    final place = _places[anchor.row];
    if (place == null) return 0; // it was deleted or hidden
    var shift = 0.0;
    int? near;
    for (final (:row, box: _, :at) in _built) {
      if (row == anchor.row) {
        shift = at - anchor.distance - position.pixels;
        near = null;
        break;
      }
      near ??= _places[row];
    }
    // So much came or went that it isn't built any more: a page at a time.
    if (near != null) {
      shift = position.viewportDimension * (place > near ? 1 : -1);
    }
    if (position.pixels + shift < 0) shift = -position.pixels;
    if (shift.abs() < 0.5) return 0;
    _corrections++;
    _moved = true;
    if (shift > 0) _below = true;
    return shift;
  }

  RenderBox? _boxOf(Object row) =>
      _built.where((b) => b.row == row).firstOrNull?.box;

  /// Where to scroll to for the top of [row] to be [at] of the way down the
  /// view. Null when the row isn't built.
  double? _offsetFor(Object row, double at) {
    final box = _boxOf(row);
    if (box == null) return null;
    final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 1).offset;
    return (top + at * position.viewportDimension).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
  }

  /// Whether the top of [row] is in view.
  bool isTopShown(Object row) {
    final box = hasClients ? _boxOf(row) : null;
    if (box == null) return false;
    // In a reversed list a row's top is its far edge.
    final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 1).offset;
    return top <= position.pixels + 0.5 &&
        top + position.viewportDimension > position.pixels;
  }

  /// A place near [row], from the heights of the rows that are built.
  double _guess(Object row) {
    final place = _places[row]!;
    final built = _built.where((b) => _places.containsKey(b.row)).toList();
    if (built.isEmpty) return place * 80;
    int placeOf(({Object row, RenderBox box, double at}) b) => _places[b.row]!;
    final height =
        built.fold(0.0, (sum, b) => sum + b.box.size.height) / built.length;
    final nearest = built.reduce(
      (a, b) =>
          (placeOf(a) - place).abs() <= (placeOf(b) - place).abs() ? a : b,
    );
    return nearest.at +
        (place - placeOf(nearest)) * height -
        position.viewportDimension / 2;
  }

  /// Scrolls until the top of [row] is [at] of the way down the view, or as
  /// near as the list allows. A row that isn't built yet is reached in steps.
  /// With [slide] the last stretch is seen moving. Stops when the person
  /// scrolls. Says whether the row is there.
  Future<bool> goTo(
    Object row, {
    required double at,
    bool slide = false,
  }) async {
    final turn = ++_turn;
    for (var step = 0; step < 20; step++) {
      if (!hasClients || !_places.containsKey(row)) return false;
      final to = _offsetFor(row, at);
      if (to != null && (to - offset).abs() < 1) break;
      if (to != null && slide) {
        slide = false;
        await animateTo(
          to,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      } else {
        final next = (to ?? _guess(row)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        jumpTo(next);
      }
      await WidgetsBinding.instance.endOfFrame;
      if (_gone || turn != _turn || !hasClients) return false;
      // A finger on the list goes first.
      if (position.isScrollingNotifier.value) break;
    }
    if (_boxOf(row) == null) return false;
    _below = offset > _atBottom;
    notifyListeners();
    return true;
  }

  /// Moves a screen reader to [row].
  void focusOn(Object row) => _spots[row]?.context
      .findRenderObject()
      ?.sendSemanticsEvent(const FocusSemanticEvent());
}

class _ChatScrollPosition extends ScrollPositionWithSingleContext {
  _ChatScrollPosition({
    required this.controller,
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  final ChatScrollController controller;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // Within the same frame, so nothing is ever seen out of place.
    final shift = hasPixels && controller.hasClients
        ? controller._correction()
        : 0.0;
    if (shift != 0) {
      correctBy(shift);
      return false;
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// One row of a chat, which [controller] can find by [row]. While [marked],
/// it stands out.
class ChatSpot extends StatefulWidget {
  const ChatSpot({
    required this.controller,
    required this.row,
    required this.child,
    this.marked = false,
    super.key,
  });

  final ChatScrollController controller;

  /// What tells this row from the others, however they move.
  final Object row;
  final bool marked;
  final Widget child;

  @override
  State<ChatSpot> createState() => _ChatSpotState();
}

class _ChatSpotState extends State<ChatSpot> {
  /// This row as the list knows it.
  RenderBox? get _listChild {
    RenderObject? at = mounted ? context.findRenderObject() : null;
    while (at != null && at.parentData is! SliverMultiBoxAdaptorParentData) {
      at = at.parent;
    }
    return at is RenderBox ? at : null;
  }

  void _leave(ChatSpot from) {
    // Another row's widget may have taken the place already.
    if (from.controller._spots[from.row] == this) {
      from.controller._spots.remove(from.row);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller._spots[widget.row] = this;
  }

  @override
  void didUpdateWidget(ChatSpot old) {
    super.didUpdateWidget(old);
    if (old.row != widget.row || old.controller != widget.controller) {
      _leave(old);
    }
    widget.controller._spots[widget.row] = this;
  }

  // Rows out of reach are let go in the middle of a layout, when the list is
  // still asked where its rows are.
  @override
  void deactivate() {
    _leave(widget);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    widget.controller._spots[widget.row] = this;
  }

  @override
  Widget build(BuildContext context) {
    final colour = Theme.of(context).colorScheme.primary;
    final marked = widget.marked;
    return Semantics(
      container: true,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
        foregroundDecoration: BoxDecoration(
          color: colour.withValues(alpha: marked ? 0.2 : 0),
          border: Border.all(
            color: colour.withValues(alpha: marked ? 1 : 0),
            width: 2,
          ),
          borderRadius: BorderRadius.circular(18),
        ),
        child: widget.child,
      ),
    );
  }
}
