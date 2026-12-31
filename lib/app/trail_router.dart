/// Finds the shortest walk between two places along downloaded trails.
/// Pure sums: the caller runs it away from the screen's isolate.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import 'range_rings.dart' show metresBetween;
import 'trail_data.dart';

/// How far from a trail a start or finish can be, in metres.
const trailReach = 500.0;

/// A comfortable walking pace on easy ground, in metres an hour.
const walkingPace = 4000.0;

/// Why there's no route.
enum TrailRouteProblem {
  /// The start isn't in a downloaded area.
  noArea,

  /// No trail within [trailReach] of the start.
  startTooFar,

  /// No trail within [trailReach] of the finish.
  endTooFar,

  /// Both are by a trail, but the trails don't meet.
  notConnected,

  /// As above, and there was too much trail data to look through all of it.
  tooMuchData,

  /// The start and finish are the same place.
  samePlace,

  /// A downloaded file is missing or damaged.
  damaged,
}

/// What looking for a route gave: [TrailRoute] or [NoTrailRoute].
sealed class TrailRouteResult {
  const TrailRouteResult();
}

final class NoTrailRoute extends TrailRouteResult {
  const NoTrailRoute(this.problem);

  final TrailRouteProblem problem;
}

/// A walk along trails.
final class TrailRoute extends TrailRouteResult {
  const TrailRoute({
    required this.points,
    required this.trailMetres,
    required this.startOffMetres,
    required this.endOffMetres,
  });

  /// The line along the trails, from where the start meets a trail to where
  /// the finish does.
  final List<LatLng> points;

  /// The length along the trails.
  final double trailMetres;

  /// How far the start is from the trail, in a straight line.
  final double startOffMetres;

  /// How far the finish is from the trail, in a straight line.
  final double endOffMetres;

  /// The whole walk, with the ground to and from the trail.
  double get metres => trailMetres + startOffMetres + endOffMetres;

  /// A rough time at [walkingPace], to the nearest five minutes and never
  /// under five. It knows nothing about hills or hard ground.
  Duration get walkingTime {
    final minutes = metres / walkingPace * 60;
    return Duration(minutes: math.max(1, (minutes / 5).round()) * 5);
  }
}

/// Where a place meets the trails: on the piece from [a] to [b].
typedef _Meeting = ({int a, int b, LatLng at, double metres});

/// The trails of one or more areas joined into one network. Trails join
/// where they share a point, also when they came from different areas.
final class TrailNetwork {
  TrailNetwork._(this._keys, this._pieces, this._first, this._next, this._part);

  /// Every point once, as latitude and longitude packed in one number, in
  /// order.
  final Int64List _keys;

  /// The pieces between neighbouring points, as two point numbers packed in
  /// one, the smaller first.
  final Int64List _pieces;

  /// For point `i`, its neighbours are `_next[_first[i] .. _first[i + 1]]`.
  final Int32List _first;
  final Int32List _next;

  /// Which connected part of the network each point is in.
  final Int32List _part;

  static const _shift = 1 << 32;
  static const _south = 90 * trailUnits;
  static const _west = 180 * trailUnits;

  static int _key(int latitude, int longitude) =>
      (latitude + _south) * _shift + longitude + _west;

  /// Joins [areas].
  factory TrailNetwork(List<TrailLines> areas) {
    var total = 0, lines = 0;
    for (final area in areas) {
      total += area.points;
      lines += area.count;
    }
    final all = Int64List(total);
    var n = 0;
    for (final area in areas) {
      for (var i = 0; i < area.points; i++) {
        all[n++] = _key(area.latitudes[i], area.longitudes[i]);
      }
    }
    final keys = _sortedOnce(all);

    final pieces = Int64List(total - lines);
    n = 0;
    for (final area in areas) {
      for (var line = 0; line < area.count; line++) {
        var before = -1;
        for (var i = area.starts[line]; i < area.starts[line + 1]; i++) {
          final here = _find(
            keys,
            _key(area.latitudes[i], area.longitudes[i]),
          );
          if (before >= 0) {
            pieces[n++] =
                math.min(before, here) * _shift + math.max(before, here);
          }
          before = here;
        }
      }
    }
    final once = _sortedOnce(pieces);

    final first = Int32List(keys.length + 1);
    for (final piece in once) {
      first[piece ~/ _shift + 1]++;
      first[piece % _shift + 1]++;
    }
    for (var i = 0; i < keys.length; i++) {
      first[i + 1] += first[i];
    }
    final next = Int32List(once.length * 2);
    final fill = Int32List.fromList(first);
    final part = Int32List(keys.length);
    for (var i = 0; i < part.length; i++) {
      part[i] = i;
    }
    int root(int i) {
      var at = i;
      while (part[at] != at) {
        at = part[at] = part[part[at]];
      }
      return at;
    }

    for (final piece in once) {
      final a = piece ~/ _shift, b = piece % _shift;
      next[fill[a]++] = b;
      next[fill[b]++] = a;
      part[root(a)] = root(b);
    }
    for (var i = 0; i < part.length; i++) {
      part[i] = root(i);
    }
    return TrailNetwork._(keys, once, first, next, part);
  }

  /// [items] in order, each once.
  static Int64List _sortedOnce(Int64List items) {
    items.sort();
    var n = 0;
    for (var i = 0; i < items.length; i++) {
      if (i == 0 || items[i] != items[i - 1]) items[n++] = items[i];
    }
    return Int64List.sublistView(items, 0, n);
  }

  static int _find(Int64List keys, int key) {
    var low = 0, high = keys.length - 1;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (keys[middle] < key) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  double _latitude(int point) =>
      (_keys[point] ~/ _shift - _south) / trailUnits;
  double _longitude(int point) =>
      (_keys[point] % _shift - _west) / trailUnits;
  LatLng _at(int point) => LatLng(_latitude(point), _longitude(point));

  /// The nearest spot on each connected part of the network within
  /// [trailReach] of [from]: anywhere along a trail, not only at its points.
  Map<int, _Meeting> _meetings(LatLng from) {
    const metresPerDegree = 111195.0;
    final perLon =
        metresPerDegree * math.cos(from.latitude * math.pi / 180);
    // A flat map around the place is plenty exact over 500 m.
    final reachLat = trailReach * 1.01 / metresPerDegree;
    final reachLon = trailReach * 1.01 / math.max(perLon, 1);
    final best = <int, ({int a, int b, double along, double metres})>{};
    for (final piece in _pieces) {
      final a = piece ~/ _shift, b = piece % _shift;
      final aLat = _latitude(a) - from.latitude;
      final bLat = _latitude(b) - from.latitude;
      if (aLat > reachLat && bLat > reachLat) continue;
      if (aLat < -reachLat && bLat < -reachLat) continue;
      final aLon = _longitude(a) - from.longitude;
      final bLon = _longitude(b) - from.longitude;
      if (aLon > reachLon && bLon > reachLon) continue;
      if (aLon < -reachLon && bLon < -reachLon) continue;
      final ax = aLon * perLon, ay = aLat * metresPerDegree;
      final dx = bLon * perLon - ax, dy = bLat * metresPerDegree - ay;
      final long = dx * dx + dy * dy;
      final along = long == 0
          ? 0.0
          : (-(ax * dx + ay * dy) / long).clamp(0.0, 1.0);
      final x = ax + dx * along, y = ay + dy * along;
      final metres = math.sqrt(x * x + y * y);
      if (metres > trailReach) continue;
      final known = best[_part[a]];
      if (known == null || metres < known.metres) {
        best[_part[a]] = (a: a, b: b, along: along, metres: metres);
      }
    }
    return best.map((part, m) {
      final a = _at(m.a), b = _at(m.b);
      return MapEntry(part, (
        a: m.a,
        b: m.b,
        at: LatLng(
          a.latitude + (b.latitude - a.latitude) * m.along,
          a.longitude + (b.longitude - a.longitude) * m.along,
        ),
        metres: m.metres,
      ));
    });
  }

  /// The shortest walk from [start] to [end].
  TrailRouteResult route(LatLng start, LatLng end) {
    final starts = _meetings(start);
    if (starts.isEmpty) return const NoTrailRoute(TrailRouteProblem.startTooFar);
    final ends = _meetings(end);
    if (ends.isEmpty) return const NoTrailRoute(TrailRouteProblem.endTooFar);
    // The nearest trails, unless they lead nowhere near each other: then
    // the nearest ones that do meet.
    int? part;
    var least = double.infinity;
    for (final key in starts.keys) {
      final there = ends[key];
      if (there == null) continue;
      final off = starts[key]!.metres + there.metres;
      if (off < least) {
        least = off;
        part = key;
      }
    }
    if (part == null) return const NoTrailRoute(TrailRouteProblem.notConnected);
    final from = starts[part]!, to = ends[part]!;
    final points = _walk(from, to);
    var metres = 0.0;
    for (var i = 1; i < points.length; i++) {
      metres += metresBetween(points[i - 1], points[i]);
    }
    if (metres < 1) return const NoTrailRoute(TrailRouteProblem.samePlace);
    return TrailRoute(
      points: points,
      trailMetres: metres,
      startOffMetres: from.metres,
      endOffMetres: to.metres,
    );
  }

  /// A* from one meeting to another in the same connected part.
  List<LatLng> _walk(_Meeting from, _Meeting to) {
    final goal = _keys.length;
    final cost = Float64List(goal + 1)
      ..fillRange(0, goal + 1, double.infinity);
    // -1 is the start itself.
    final before = Int32List(goal + 1)..fillRange(0, goal + 1, -1);
    final done = Uint8List(goal + 1);
    final queue = _Queue();
    // A hair under the straight line, so rounding never makes it too long.
    double left(LatLng at) => metresBetween(at, to.at) * 0.999999;

    void reach(int point, int by, double metres, LatLng at) {
      if (metres >= cost[point]) return;
      cost[point] = metres;
      before[point] = by;
      queue.add(point, metres + (point == goal ? 0 : left(at)));
    }

    final sameTrail =
        from.a == to.a && from.b == to.b; // Both on one straight piece.
    if (sameTrail) reach(goal, -1, metresBetween(from.at, to.at), to.at);
    for (final point in [from.a, from.b]) {
      final at = _at(point);
      reach(point, -1, metresBetween(from.at, at), at);
    }
    while (queue.isNotEmpty) {
      final point = queue.take();
      if (point == goal) break;
      if (done[point] == 1) continue;
      done[point] = 1;
      final here = _at(point);
      if (point == to.a || point == to.b) {
        reach(goal, point, cost[point] + metresBetween(here, to.at), to.at);
      }
      for (var i = _first[point]; i < _first[point + 1]; i++) {
        final other = _next[i];
        if (done[other] == 1) continue;
        final at = _at(other);
        reach(other, point, cost[point] + metresBetween(here, at), at);
      }
    }
    final line = [to.at];
    for (var at = before[goal]; at >= 0; at = before[at]) {
      line.add(_at(at));
    }
    line.add(from.at);
    // A meeting that is exactly on a point gives it twice.
    final out = <LatLng>[];
    for (final at in line.reversed) {
      if (out.isEmpty || out.last != at) out.add(at);
    }
    return out;
  }
}

/// Point numbers, the one with the smallest [add]ed value first.
class _Queue {
  var _values = Float64List(256);
  var _points = Int32List(256);
  int _length = 0;

  bool get isNotEmpty => _length > 0;

  void add(int point, double value) {
    if (_length == _points.length) {
      _values = Float64List(_length * 2)..setAll(0, _values);
      _points = Int32List(_length * 2)..setAll(0, _points);
    }
    var i = _length++;
    while (i > 0) {
      final up = (i - 1) >> 1;
      if (_values[up] <= value) break;
      _values[i] = _values[up];
      _points[i] = _points[up];
      i = up;
    }
    _values[i] = value;
    _points[i] = point;
  }

  int take() {
    final top = _points[0];
    final value = _values[--_length];
    final point = _points[_length];
    var i = 0;
    while (true) {
      var down = i * 2 + 1;
      if (down >= _length) break;
      if (down + 1 < _length && _values[down + 1] < _values[down]) down++;
      if (_values[down] >= value) break;
      _values[i] = _values[down];
      _points[i] = _points[down];
      i = down;
    }
    _values[i] = value;
    _points[i] = point;
    return top;
  }
}

/// [line] with at most [most] points, keeping the ones that shape it: the
/// corners stay and points along a straight stretch go.
List<LatLng> simplifyLine(List<LatLng> line, int most) {
  if (line.length <= most || most < 2) return line;
  // Each pass adds the point furthest from the line so far, until there
  // are enough.
  final kept = <int>{0, line.length - 1};
  final queue = <({int from, int to, int at, double off})>[];
  void consider(int from, int to) {
    if (to - from < 2) return;
    var at = from + 1;
    var off = -1.0;
    for (var i = from + 1; i < to; i++) {
      final d = _offLine(line[i], line[from], line[to]);
      if (d > off) {
        off = d;
        at = i;
      }
    }
    queue.add((from: from, to: to, at: at, off: off));
  }

  consider(0, line.length - 1);
  while (kept.length < most && queue.isNotEmpty) {
    var worst = 0;
    for (var i = 1; i < queue.length; i++) {
      if (queue[i].off > queue[worst].off) worst = i;
    }
    final next = queue.removeAt(worst);
    if (next.off <= 0) break;
    kept.add(next.at);
    consider(next.from, next.at);
    consider(next.at, next.to);
  }
  return [for (final i in kept.toList()..sort()) line[i]];
}

/// How far [p] is from the straight piece [a] to [b], in metres on a flat
/// map.
double _offLine(LatLng p, LatLng a, LatLng b) {
  const perDegree = 111195.0;
  final perLon = perDegree * math.cos(p.latitude * math.pi / 180);
  final ax = (a.longitude - p.longitude) * perLon;
  final ay = (a.latitude - p.latitude) * perDegree;
  final dx = (b.longitude - a.longitude) * perLon;
  final dy = (b.latitude - a.latitude) * perDegree;
  final long = dx * dx + dy * dy;
  final t = long == 0 ? 0.0 : (-(ax * dx + ay * dy) / long).clamp(0.0, 1.0);
  final x = ax + dx * t, y = ay + dy * t;
  return math.sqrt(x * x + y * y);
}
