import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Up to this far from the newest message, a chat counts as being at the
/// bottom, and moves up for what comes in.
const _atBottom = 24.0;

/// How often one layout may move the view. Flutter gives up on a list after
/// ten rounds, and the list's own corrections count too.
const _mostCorrections = 6;

/// A row, and how far its lower edge is from the bottom of the view.
typedef _Held = ({Object row, double distance});

/// Scrolls a chat: a reversed list, which starts at the bottom, with rows of
/// any height that are only built near the screen. Every row sits in a
/// [ChatSpot].
///
/// It keeps what is being read where it is when messages come or go below,
/// and it can go to a row that isn't built yet.
class ChatScrollController extends ScrollController {
  final _spots = <Object, _ChatSpotState>{};

  /// The oldest first, and how many rows are below each.
  List<Object> _rows = const [];
  Map<Object, int> _places = const {};

  /// How tall rows were when they were last laid out, also those that were
  /// only passed on the way.
  final _heights = <Object, double>{};

  /// What was in view before the rows changed, the lowest first, and the
  /// places all rows had then. Kept until the frame is done, as the rows can
  /// change more than once in it.
  ({List<_Held> shown, Map<Object, int> places})? _before;

  /// The row to keep in place in the next layout.
  _Held? _anchor;
  int _corrections = 0;
  double _shifted = 0;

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
    if (_before == null &&
        hasClients &&
        position.hasPixels &&
        position.pixels > _atBottom) {
      final shown = _shownRows();
      if (shown.isNotEmpty) _before = (shown: shown, places: _places);
    }
    _rows = rows;
    _places = {for (final (i, row) in rows.indexed) row: last - i};
    _heights.removeWhere((row, _) => !_places.containsKey(row));
    _anchor = _rowToHold();
    _corrections = 0;
    _shifted = 0;
    if (_anchor != null) {
      // Rows as tall as the ones before them wouldn't be laid out again.
      final box = _built.first.box;
      (RenderAbstractViewport.of(box) as RenderObject).markNeedsLayout();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _before = null;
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

  /// The rows in view, the lowest first. None right after a long jump, when
  /// the rows there still have to be built.
  List<_Held> _shownRows() => [
    for (final (:row, :box, :at) in _built)
      if (box.hasSize &&
          at + box.size.height > position.pixels &&
          at < position.pixels + position.viewportDimension)
        (row: row, distance: at - position.pixels),
  ]..sort((a, b) => a.distance.compareTo(b.distance));

  /// The rows being read, while the chat isn't at the bottom.
  Iterable<Object> get rowsInView =>
      hasClients && position.hasPixels && position.pixels > _atBottom
      ? _shownRows().map((s) => s.row)
      : const [];

  /// The lowest row that was in view and is still there. When all of those
  /// are gone, the nearest one that is left, at the bottom of the view.
  _Held? _rowToHold() {
    final before = _before;
    if (before == null) return null;
    for (final held in before.shown) {
      if (_places.containsKey(held.row)) return held;
    }
    final lowest = before.places[before.shown.first.row];
    final highest = before.places[before.shown.last.row];
    if (lowest == null || highest == null) return null;
    Object? nearest;
    var least = 0;
    for (final MapEntry(key: row, value: place) in before.places.entries) {
      if (!_places.containsKey(row)) continue;
      final away = place > highest ? place - highest : lowest - place;
      if (nearest == null || away < least) {
        nearest = row;
        least = away;
      }
    }
    return nearest == null ? null : (row: nearest, distance: 0);
  }

  /// How far the view has to move, during layout, to keep the anchor where
  /// it was. The list now ends at [end]: when rows got smaller, it can be
  /// too short for the anchor to stay quite where it was.
  double _correction(double end) {
    final anchor = _anchor;
    if (anchor == null || _corrections >= _mostCorrections) return 0;
    var shift = 0.0;
    var found = false;
    final built = <({int place, double at})>[];
    for (final (:row, box: _, :at) in _built) {
      if (row == anchor.row) {
        shift = at - anchor.distance - position.pixels;
        found = true;
        break;
      }
      if (_places[row] case final place?) built.add((place: place, at: at));
    }
    // So much came or went that it isn't built any more.
    if (!found) shift = _shiftTowards(anchor, built);
    // The list would pull it back, and the two would never agree.
    if (found && position.pixels + shift > end) shift = end - position.pixels;
    if (position.pixels + shift < 0) shift = -position.pixels;
    if (shift.abs() < 0.5) return 0;
    _corrections++;
    _moved = true;
    _shifted += shift;
    if (_shifted > 0) _below = true;
    return shift;
  }

  /// How far it is to [anchor], which isn't one of the rows that are [built].
  double _shiftTowards(_Held anchor, List<({int place, double at})> built) {
    if (built.isEmpty) return 0;
    final place = _places[anchor.row]!;
    final shift =
        _whereabouts(place, built) - anchor.distance - position.pixels;
    // It is out of reach, so at least some way.
    final least = position.viewportDimension / 4;
    return built.any((b) => b.place > place)
        ? math.min(shift, -least)
        : math.max(shift, least);
  }

  /// Where the lower edge of the row at [place] is, going from the nearest of
  /// the rows that are [built]. Exact once the rows between have been laid
  /// out; until then they count as tall as the ones before them.
  double _whereabouts(int place, List<({int place, double at})> built) {
    final near = built.reduce(
      (a, b) => (a.place - place).abs() <= (b.place - place).abs() ? a : b,
    );
    final way = place > near.place ? 1 : -1;
    double? heightAt(int place) => _heights[_rows[_rows.length - 1 - place]];
    final before = [
      for (var i = 0; i < 30; i++)
        if (near.place - way * i case final p when p >= 0 && p < _rows.length)
          ?heightAt(p),
    ];
    final usual = before.isEmpty
        ? position.viewportDimension
        : before.fold(0.0, (sum, h) => sum + h) / before.length;
    var at = near.at;
    for (var p = near.place; p != place; p += way) {
      // From one lower edge to the next is the height of the lower row.
      at += way * (heightAt(way > 0 ? p : p - 1) ?? usual);
    }
    return at;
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

  /// A place near [row], from the heights of rows that have been laid out.
  double _guess(Object row) {
    final place = _places[row]!;
    final built = [
      for (final (:row, box: _, :at) in _built)
        if (_places[row] case final place?) (place: place, at: at),
    ];
    if (built.isEmpty) return place * 80;
    return _whereabouts(place, built) - position.viewportDimension / 2;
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
      if ((position as _ChatScrollPosition).isHeld) break;
    }
    if (_boxOf(row) == null) return false;
    _below = offset > _atBottom;
    notifyListeners();
    return true;
  }

  /// Goes to the newest message. Rows on the way down that turn out to be
  /// taller or smaller than they seemed can leave the view a bit above it,
  /// so it looks again.
  Future<void> goDown() async {
    final turn = ++_turn;
    for (var step = 0; step < 5 && hasClients; step++) {
      jumpTo(0);
      await WidgetsBinding.instance.endOfFrame;
      if (_gone || turn != _turn || !hasClients || offset < 0.5) return;
      if ((position as _ChatScrollPosition).isHeld) return;
    }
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

  /// Whether a finger is on the list. Coming back from beyond the oldest row
  /// is scrolling too, but not by the person.
  bool get isHeld =>
      activity is HoldScrollActivity || activity is DragScrollActivity;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // Within the same frame, so nothing is ever seen out of place.
    final shift = hasPixels && controller.hasClients
        ? controller._correction(maxScrollExtent)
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
    return _Measured(
      onHeight: (height) => widget.controller._heights[widget.row] = height,
      child: Semantics(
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
      ),
    );
  }
}

/// Tells how tall [child] is each time it has been laid out.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});

  final ValueSetter<double> onHeight;

  @override
  _RenderMeasured createRenderObject(BuildContext context) =>
      _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) {
    renderObject.onHeight = onHeight;
  }
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this._onHeight);

  double? _height;
  ValueSetter<double> _onHeight;
  set onHeight(ValueSetter<double> value) {
    _onHeight = value;
    // Another row may have come here with the same height.
    if (_height case final height?) value(height);
  }

  @override
  void performLayout() {
    super.performLayout();
    _onHeight(_height = size.height);
  }
}
