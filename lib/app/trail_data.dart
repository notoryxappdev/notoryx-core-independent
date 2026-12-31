/// Trails and named places as downloaded from OpenStreetMap data, and how
/// they're kept in files on the phone.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import 'capped_fetch.dart';
import 'places.dart' show validCoordinates;

/// The most points one area's trails can have.
const maxTrailPoints = 1000000;

/// The most named places kept for one area.
const maxTrailPlaces = 20000;

/// The longest place name kept.
const maxTrailPlaceName = 80;

/// Coordinates are kept as whole numbers, this many to a degree: the
/// precision the map data itself has.
const trailUnits = 10000000;

/// A box on the map, in degrees. Never crosses the date line.
typedef TrailBox = ({double south, double west, double north, double east});

/// The size of [box] in square kilometres.
double boxSquareKm(TrailBox box) {
  const radiusKm = 6371.0088;
  double rad(double degrees) => degrees * math.pi / 180;
  return (math.sin(rad(box.north)) - math.sin(rad(box.south))) *
      rad(box.east - box.west) *
      radiusKm *
      radiusKm;
}

/// Whether [a] and [b] touch or overlap.
bool boxesMeet(TrailBox a, TrailBox b) =>
    a.south <= b.north &&
    b.south <= a.north &&
    a.west <= b.east &&
    b.west <= a.east;

/// [box] with [metres] more on every side.
TrailBox widerBox(TrailBox box, double metres) {
  final up = metres / 111000;
  final widest = math.max(box.south.abs(), box.north.abs());
  final side = up / math.max(0.01, math.cos(widest * math.pi / 180));
  return (
    south: box.south - up,
    west: box.west - side,
    north: box.north + up,
    east: box.east + side,
  );
}

/// Whether [at] is inside [box].
bool boxHolds(TrailBox box, LatLng at) =>
    at.latitude >= box.south &&
    at.latitude <= box.north &&
    at.longitude >= box.west &&
    at.longitude <= box.east;

/// The kinds of named place that come with an area. Saved by name.
enum TrailPlaceKind {
  peak,
  saddle,
  spring,
  hut,
  camp,
  viewpoint,
  shelter,
  trailhead,
  settlement,
}

/// A named place from the map data.
final class TrailPlace {
  const TrailPlace(this.kind, this.name, this.at);

  final TrailPlaceKind kind;
  final String name;
  final LatLng at;

  @override
  bool operator ==(Object other) =>
      other is TrailPlace &&
      other.kind == kind &&
      other.name == name &&
      other.at == at;

  @override
  int get hashCode => Object.hash(kind, name, at);
}

/// The trails of one area: many lines, with every point in two flat lists
/// so a big area stays small in memory.
final class TrailLines {
  const TrailLines({
    required this.latitudes,
    required this.longitudes,
    required this.starts,
  });

  /// In [trailUnits] to a degree.
  final Int32List latitudes;
  final Int32List longitudes;

  /// Where each line starts in the lists, then the total at the end.
  final Int32List starts;

  int get points => latitudes.length;
  int get count => starts.length - 1;

  LatLng at(int index) =>
      LatLng(latitudes[index] / trailUnits, longitudes[index] / trailUnits);

  /// The box all the points are in, or null without any.
  TrailBox? get box {
    if (points == 0) return null;
    var south = latitudes[0], north = south;
    var west = longitudes[0], east = west;
    for (var i = 1; i < points; i++) {
      south = math.min(south, latitudes[i]);
      north = math.max(north, latitudes[i]);
      west = math.min(west, longitudes[i]);
      east = math.max(east, longitudes[i]);
    }
    return (
      south: south / trailUnits,
      west: west / trailUnits,
      north: north / trailUnits,
      east: east / trailUnits,
    );
  }

  /// The lines that come into [box], at most [mostLines] of them and with
  /// at most [mostPoints] points in all, for drawing.
  List<List<LatLng>> within(
    TrailBox box, {
    int mostLines = 3000,
    int mostPoints = 40000,
  }) {
    final south = (box.south * trailUnits).round();
    final north = (box.north * trailUnits).round();
    final west = (box.west * trailUnits).round();
    final east = (box.east * trailUnits).round();
    final out = <List<LatLng>>[];
    var drawn = 0;
    for (var line = 0; line < count; line++) {
      final from = starts[line], to = starts[line + 1];
      var low = 1 << 31, high = -(1 << 31), left = 1 << 31, right = -(1 << 31);
      for (var i = from; i < to; i++) {
        low = math.min(low, latitudes[i]);
        high = math.max(high, latitudes[i]);
        left = math.min(left, longitudes[i]);
        right = math.max(right, longitudes[i]);
      }
      if (high < south || low > north || right < west || left > east) continue;
      drawn += to - from;
      if (out.length >= mostLines || drawn > mostPoints) break;
      out.add([for (var i = from; i < to; i++) at(i)]);
    }
    return out;
  }
}

/// Collects lines one at a time.
class TrailLinesBuilder {
  final _latitudes = _GrowingInts();
  final _longitudes = _GrowingInts();
  final _starts = _GrowingInts()..add(0);

  int get points => _latitudes.length;

  /// Adds a line of points in [trailUnits]. Repeated points are dropped,
  /// and so is a line with fewer than two left.
  void add(List<(int, int)> line) {
    final from = _latitudes.length;
    for (final (latitude, longitude) in line) {
      final last = _latitudes.length - 1;
      if (last >= from &&
          _latitudes[last] == latitude &&
          _longitudes[last] == longitude) {
        continue;
      }
      _latitudes.add(latitude);
      _longitudes.add(longitude);
    }
    if (_latitudes.length - from < 2) {
      _latitudes.length = from;
      _longitudes.length = from;
      return;
    }
    _starts.add(_latitudes.length);
  }

  TrailLines build() => TrailLines(
    latitudes: _latitudes.take(),
    longitudes: _longitudes.take(),
    starts: _starts.take(),
  );
}

class _GrowingInts {
  var _items = Int32List(1024);
  int length = 0;

  int operator [](int index) => _items[index];

  void add(int value) {
    if (length == _items.length) {
      _items = Int32List(length * 2)..setAll(0, _items);
    }
    _items[length++] = value;
  }

  Int32List take() =>
      Int32List.fromList(Int32List.sublistView(_items, 0, length));
}

// Asking the map data service

/// The kinds of road and path a person can walk on.
const _walkable = {
  'path',
  'track',
  'footway',
  'bridleway',
  'cycleway',
  'steps',
  'living_street',
  'pedestrian',
  'residential',
  'service',
  'unclassified',
  'tertiary',
  'secondary',
};

/// The question to the map data service: every walkable way in [box] with
/// its line, and the named places.
String trailQuery(TrailBox box) {
  String degrees(double value) => value.toStringAsFixed(6);
  final where = [
    box.south,
    box.west,
    box.north,
    box.east,
  ].map(degrees).join(',');
  return '[out:json][timeout:90];'
      'way["highway"~"^(${_walkable.join('|')})\$"]($where);'
      'out tags geom qt;'
      '('
      'node["natural"~"^(peak|saddle|spring)\$"]["name"]($where);'
      'node["highway"="trailhead"]["name"]($where);'
      'node["place"~"^(city|town|village|hamlet)\$"]["name"]($where);'
      'nwr["tourism"~"^(alpine_hut|wilderness_hut|camp_site|viewpoint)\$"]'
      '["name"]($where);'
      'nwr["amenity"="shelter"]["name"]($where);'
      ');'
      'out tags center qt;';
}

/// Why an answer can't be used.
enum TrailReadProblem {
  /// Not an answer at all, or cut short.
  broken,

  /// The service gave up part way, so trails could be missing.
  incomplete,

  /// More than [maxTrailPoints].
  tooMuch,

  /// It was fine, but there are no trails there.
  nothing,
}

class TrailReadException implements Exception {
  const TrailReadException(this.problem);

  final TrailReadProblem problem;

  @override
  String toString() => 'TrailReadException(${problem.name})';
}

/// The trails and places in an answer.
typedef TrailReading = ({TrailLines lines, List<TrailPlace> places});

/// Whether a person may walk on a way with these [tags]. What is said
/// about walking counts before what is said about everyone.
bool mayWalk(Map<Object?, Object?> tags) {
  const closed = {'private', 'no'};
  final foot = tags['foot'];
  if (closed.contains(foot)) return false;
  if (const {'yes', 'designated', 'permissive'}.contains(foot)) return true;
  return !closed.contains(tags['access']);
}

/// Reads the service's answer. Goes through it one entry at a time, so a
/// big answer never becomes one huge object in memory. Throws only
/// [TrailReadException].
TrailReading readTrailReply(Uint8List bytes) {
  final lines = TrailLinesBuilder();
  final places = <TrailPlace>{};
  final rest = _eachElement(bytes, (element) {
    final tags = element['tags'];
    if (tags is! Map) return;
    if (element['geometry'] case final List<Object?> points) {
      if (!_walkable.contains(tags['highway']) || !mayWalk(tags)) return;
      _addLine(lines, points);
      if (lines.points > maxTrailPoints) {
        throw const TrailReadException(TrailReadProblem.tooMuch);
      }
      return;
    }
    if (places.length >= maxTrailPlaces) return;
    if (_place(element, tags) case final place?) places.add(place);
  });
  // The service answers "fine" even when it ran out of time, and says so
  // in a remark.
  if (rest['remark'] case final String remark
      when remark.contains('error') || remark.contains('timed out')) {
    throw const TrailReadException(TrailReadProblem.incomplete);
  }
  final built = lines.build();
  if (built.count == 0) {
    throw const TrailReadException(TrailReadProblem.nothing);
  }
  return (lines: built, places: places.toList());
}

(int, int)? _point(Object? json) {
  if (json case {'lat': final num lat, 'lon': final num lon}
      when validCoordinates(lat.toDouble(), lon.toDouble())) {
    return ((lat * trailUnits).round(), (lon * trailUnits).round());
  }
  return null;
}

void _addLine(TrailLinesBuilder lines, List<Object?> points) {
  // A missing point breaks the line in two: nothing is guessed across it.
  var run = <(int, int)>[];
  for (final json in points) {
    final point = _point(json);
    if (point != null) {
      run.add(point);
      continue;
    }
    lines.add(run);
    run = [];
  }
  lines.add(run);
}

TrailPlace? _place(Map<Object?, Object?> element, Map<Object?, Object?> tags) {
  final name = tags['name'];
  if (name is! String || name.trim().isEmpty) return null;
  final kind = switch (tags) {
    {'natural': 'peak'} => TrailPlaceKind.peak,
    {'natural': 'saddle'} => TrailPlaceKind.saddle,
    {'natural': 'spring'} => TrailPlaceKind.spring,
    {'tourism': 'alpine_hut' || 'wilderness_hut'} => TrailPlaceKind.hut,
    {'tourism': 'camp_site'} => TrailPlaceKind.camp,
    {'tourism': 'viewpoint'} => TrailPlaceKind.viewpoint,
    {'amenity': 'shelter'} => TrailPlaceKind.shelter,
    {'highway': 'trailhead'} => TrailPlaceKind.trailhead,
    {'place': 'city' || 'town' || 'village' || 'hamlet'} =>
      TrailPlaceKind.settlement,
    _ => null,
  };
  final at = _point(element['center'] ?? element);
  if (kind == null || at == null) return null;
  return TrailPlace(
    kind,
    String.fromCharCodes(name.trim().runes.take(maxTrailPlaceName)),
    LatLng(at.$1 / trailUnits, at.$2 / trailUnits),
  );
}

/// The largest single entry that's read.
const _maxElement = 8 * 1024 * 1024;

/// Calls [use] with each object in the "elements" list of the answer in
/// [bytes], and returns everything else the answer holds.
Map<Object?, Object?> _eachElement(
  Uint8List bytes,
  void Function(Map<Object?, Object?> element) use,
) {
  const broken = TrailReadException(TrailReadProblem.broken);
  // The answer is an object with a list in it, so entries are the objects
  // three brackets deep. What is outside the list is kept as it is.
  final outside = BytesBuilder();
  var depth = 0;
  var inText = false, escaped = false;
  var inElements = false;
  var from = 0, lastText = '';
  var textFrom = 0;
  for (var i = 0; i < bytes.length; i++) {
    final c = bytes[i];
    if (inText) {
      if (escaped) {
        escaped = false;
      } else if (c == 0x5C) {
        escaped = true;
      } else if (c == 0x22) {
        inText = false;
        if (depth == 1 && i - textFrom < 32) {
          lastText = String.fromCharCodes(bytes, textFrom, i);
        }
      }
      continue;
    }
    switch (c) {
      case 0x22:
        inText = true;
        textFrom = i + 1;
      case 0x7B || 0x5B: // { [
        if (depth == 1 && c == 0x5B && lastText == 'elements') {
          inElements = true;
          outside.add(Uint8List.sublistView(bytes, from, i + 1));
        }
        if (depth == 2 && inElements) from = i;
        if (++depth > 32) throw broken;
      case 0x7D || 0x5D: // } ]
        if (--depth < 0) throw broken;
        if (depth == 2 && inElements) {
          if (i + 1 - from > _maxElement) throw broken;
          final Object? element;
          try {
            element = jsonDecode(
              utf8.decode(
                Uint8List.sublistView(bytes, from, i + 1),
                allowMalformed: true,
              ),
            );
          } on FormatException {
            throw broken;
          }
          if (element is Map) use(element);
        } else if (depth == 1 && inElements) {
          inElements = false;
          from = i;
        }
    }
  }
  if (depth != 0 || inText) throw broken;
  outside.add(Uint8List.sublistView(bytes, from));
  if (outside.length > _maxElement) throw broken;
  try {
    final rest = jsonDecode(utf8.decode(outside.takeBytes()));
    if (rest is Map && rest['elements'] is List) return rest;
  } on FormatException {
    // Falls through to broken.
  }
  throw broken;
}

// Files

const _magic = [0x54, 0x52, 0x4C, 0x31]; // "TRL1"

/// The most bytes a trail file unpacks to: every point needs at most ten,
/// and every line has at least two points.
const _maxTrailFile = maxTrailPoints * 13 + 64;

const _maxPlacesFile = 8 * 1024 * 1024;

/// [lines] packed for a file: each point as the step from the one before.
Uint8List packTrailLines(TrailLines lines) {
  final out = BytesBuilder()..add(_magic);
  void number(int value) {
    var left = value;
    while (left >= 0x80) {
      out.addByte(left & 0x7F | 0x80);
      left >>= 7;
    }
    out.addByte(left);
  }

  void step(int value) => number(value >= 0 ? value * 2 : -value * 2 - 1);

  number(lines.count);
  number(lines.points);
  var lat = 0, lon = 0;
  for (var line = 0; line < lines.count; line++) {
    number(lines.starts[line + 1] - lines.starts[line]);
    for (var i = lines.starts[line]; i < lines.starts[line + 1]; i++) {
      step(lines.latitudes[i] - lat);
      step(lines.longitudes[i] - lon);
      lat = lines.latitudes[i];
      lon = lines.longitudes[i];
    }
  }
  return Uint8List.fromList(gzip.encode(out.takeBytes()));
}

/// The trails in a file made by [packTrailLines], or null when it's
/// damaged.
TrailLines? unpackTrailLines(List<int> packed) {
  final bytes = gunzipCapped(packed, _maxTrailFile);
  if (bytes == null || bytes.length < _magic.length) return null;
  for (var i = 0; i < _magic.length; i++) {
    if (bytes[i] != _magic[i]) return null;
  }
  var at = _magic.length;
  int number() {
    var value = 0;
    for (var shift = 0; shift < 42; shift += 7) {
      if (at >= bytes.length) throw const FormatException();
      final b = bytes[at++];
      value |= (b & 0x7F) << shift;
      if (b < 0x80) return value;
    }
    throw const FormatException();
  }

  int step() {
    final value = number();
    return value.isEven ? value ~/ 2 : -(value + 1) ~/ 2;
  }

  try {
    final count = number();
    final points = number();
    // Checked before anything is set aside for them.
    if (points > maxTrailPoints || count * 2 > points) return null;
    final latitudes = Int32List(points);
    final longitudes = Int32List(points);
    final starts = Int32List(count + 1);
    var lat = 0, lon = 0, next = 0;
    for (var line = 0; line < count; line++) {
      final length = number();
      if (length < 2 || next + length > points) return null;
      for (var i = 0; i < length; i++) {
        lat += step();
        lon += step();
        if (lat.abs() > 90 * trailUnits || lon.abs() > 180 * trailUnits) {
          return null;
        }
        latitudes[next] = lat;
        longitudes[next++] = lon;
      }
      starts[line + 1] = next;
    }
    if (next != points || at != bytes.length) return null;
    return TrailLines(
      latitudes: latitudes,
      longitudes: longitudes,
      starts: starts,
    );
  } on FormatException {
    return null;
  }
}

/// [places] packed for a file.
Uint8List packTrailPlaces(List<TrailPlace> places) => Uint8List.fromList(
  gzip.encode(
    utf8.encode(
      jsonEncode([
        for (final p in places)
          [p.kind.name, p.name, p.at.latitude, p.at.longitude],
      ]),
    ),
  ),
);

/// The places in a file made by [packTrailPlaces], or null when it's
/// damaged.
List<TrailPlace>? unpackTrailPlaces(List<int> packed) {
  final bytes = gunzipCapped(packed, _maxPlacesFile);
  if (bytes == null) return null;
  try {
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! List) return null;
    return [
      for (final entry in json.take(maxTrailPlaces))
        if (entry
            case [
              final String kind,
              final String name,
              final num lat,
              final num lon,
            ]
            when validCoordinates(lat.toDouble(), lon.toDouble()))
          if (TrailPlaceKind.values.asNameMap()[kind] case final known?)
            TrailPlace(known, name, LatLng(lat.toDouble(), lon.toDouble())),
    ];
  } on FormatException {
    return null;
  }
}
