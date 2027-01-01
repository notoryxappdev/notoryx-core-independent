/// Reading waypoints and routes from GPX, KML and GeoJSON, and writing them
/// back out. Reading never throws: broken input gives a
/// [PlacesReadProblem].
library;

import 'language.dart';

import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mini_xml.dart';
import 'places.dart';

/// The largest file or pasted text that's read: 5 MB.
const maxPlacesInput = 5 * 1024 * 1024;

/// The most waypoints taken from one file. The rest count as left out.
const maxPlacesReadWaypoints = 5000;

/// The most routes taken from one file. The rest count as left out.
const maxPlacesReadRoutes = 1000;

/// Text shorter than this is read where it is; longer text is read on
/// another isolate, so a big file doesn't hold up the screen.
const _readHereBelow = 64 * 1024;

/// The file kinds this app reads and writes.
enum PlacesFormat {
  gpx('gpx'),
  kml('kml'),
  geoJson('geojson');

  const PlacesFormat(this.extension);

  /// The ending a saved file gets.
  final String extension;
}

/// Why nothing could be read.
enum PlacesReadProblem {
  /// Over [maxPlacesInput], or with more in it than can be read.
  tooBig,

  /// Not GPX, KML or GeoJSON.
  unknownFormat,

  /// It looks like one of them but can't be read.
  broken,

  /// Read fine, but there were no waypoints or routes in it.
  nothingFound,
}

/// What reading gave: [PlacesRead] or [PlacesReadFailed].
sealed class PlacesReadResult {
  const PlacesReadResult();
}

/// The waypoints and routes found. Ones with no name have an empty one.
final class PlacesRead extends PlacesReadResult {
  const PlacesRead({
    required this.format,
    required this.waypoints,
    required this.routes,
    required this.skipped,
  });

  final PlacesFormat format;
  final List<Waypoint> waypoints;
  final List<PlaceRoute> routes;

  /// Waypoints with coordinates that make no sense, and lines with fewer
  /// than two usable points.
  final int skipped;
}

/// Nothing could be read, and why.
final class PlacesReadFailed extends PlacesReadResult {
  const PlacesReadFailed(this.problem);

  final PlacesReadProblem problem;
}

/// Reads the bytes of a file.
PlacesReadResult readPlacesBytes(Uint8List bytes) {
  if (bytes.length > maxPlacesInput) {
    return const PlacesReadFailed(PlacesReadProblem.tooBig);
  }
  return readPlaces(utf8.decode(bytes, allowMalformed: true));
}

/// [readPlacesBytes] without holding up the screen when the file is big.
Future<PlacesReadResult> readPlacesBytesAway(Uint8List bytes) =>
    bytes.length < _readHereBelow
    ? Future.value(readPlacesBytes(bytes))
    : Isolate.run(() => readPlacesBytes(bytes));

/// [readPlaces] without holding up the screen when the text is long.
Future<PlacesReadResult> readPlacesAway(String text) =>
    text.length < _readHereBelow
    ? Future.value(readPlaces(text))
    : Isolate.run(() => readPlaces(text));

/// Reads GPX, KML or GeoJSON [text]. Which one is decided by what's in it.
PlacesReadResult readPlaces(String text) {
  if (text.length > maxPlacesInput) {
    return const PlacesReadFailed(PlacesReadProblem.tooBig);
  }
  try {
    final start = _firstMeaningful(text);
    if (start < 0) {
      return const PlacesReadFailed(PlacesReadProblem.unknownFormat);
    }
    final first = text[start];
    final found = _Found();
    final PlacesFormat format;
    if (first == '{' || first == '[') {
      final Object? json;
      try {
        json = jsonDecode(text);
      } on FormatException {
        return const PlacesReadFailed(PlacesReadProblem.broken);
      }
      if (!_looksLikeGeoJson(json)) {
        return const PlacesReadFailed(PlacesReadProblem.unknownFormat);
      }
      format = PlacesFormat.geoJson;
      _readGeoJson(json, found, name: '', note: '', depth: 0);
    } else if (first == '<') {
      final document = parseXml(text);
      if (document.cutShort) {
        return const PlacesReadFailed(PlacesReadProblem.tooBig);
      }
      final root = document.children.firstOrNull;
      if (root?.name == 'gpx') {
        format = PlacesFormat.gpx;
        _readGpx(document, found);
      } else if (root?.name == 'kml' ||
          const {'document', 'folder', 'placemark'}.contains(root?.name)) {
        format = PlacesFormat.kml;
        _readKml(document, found);
      } else {
        return const PlacesReadFailed(PlacesReadProblem.unknownFormat);
      }
    } else {
      return const PlacesReadFailed(PlacesReadProblem.unknownFormat);
    }
    if (found.waypoints.isEmpty && found.routes.isEmpty) {
      return PlacesReadFailed(
        found.skipped > 0
            ? PlacesReadProblem.broken
            : PlacesReadProblem.nothingFound,
      );
    }
    return PlacesRead(
      format: format,
      waypoints: found.waypoints,
      routes: found.routes,
      skipped: found.skipped,
    );
    // Whatever goes wrong inside, the person gets a plain answer.
  } on Object {
    return const PlacesReadFailed(PlacesReadProblem.broken);
  }
}

/// The index of the first character that isn't white space or a byte order
/// mark, or -1.
int _firstMeaningful(String text) {
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xFEFF) {
      continue;
    }
    return i;
  }
  return -1;
}

final class _Found {
  final waypoints = <Waypoint>[];
  final routes = <PlaceRoute>[];
  var skipped = 0;

  void waypoint(
    double? latitude,
    double? longitude, {
    double? elevation,
    String name = '',
    String note = '',
  }) {
    if (latitude == null ||
        longitude == null ||
        !validCoordinates(latitude, longitude) ||
        waypoints.length >= maxPlacesReadWaypoints) {
      skipped++;
      return;
    }
    waypoints.add(
      Waypoint(
        name: name,
        latitude: latitude,
        longitude: longitude,
        elevation: elevation,
        note: note,
      ),
    );
  }

  void route(List<PlacePoint> points, {String name = ''}) {
    if (points.length < 2 || routes.length >= maxPlacesReadRoutes) {
      skipped++;
      return;
    }
    routes.add(PlaceRoute(name: name, points: points));
  }
}

double? _number(String? text) {
  if (text == null) return null;
  final value = double.tryParse(text.trim());
  return value == null || !value.isFinite ? null : value;
}

// GPX

PlacePoint? _gpxPoint(XmlNode node) {
  final lat = _number(node.attributes['lat']);
  final lon = _number(node.attributes['lon']);
  if (lat == null || lon == null || !validCoordinates(lat, lon)) return null;
  return PlacePoint(lat, lon, elevation: _number(node.childText('ele')));
}

void _readGpx(XmlNode document, _Found found) {
  for (final node in document.descendants) {
    switch (node.name) {
      case 'wpt':
        found.waypoint(
          _number(node.attributes['lat']),
          _number(node.attributes['lon']),
          elevation: _number(node.childText('ele')),
          name: node.childText('name') ?? '',
          note: node.childText('desc') ?? node.childText('cmt') ?? '',
        );
      case 'rte':
        found.route([
          for (final p in node.childrenNamed('rtept')) ?_gpxPoint(p),
        ], name: node.childText('name') ?? '');
      case 'trk':
        // Each unbroken stretch is its own route, so a gap in the recording
        // isn't drawn as a straight line.
        final name = node.childText('name') ?? '';
        var part = 0;
        for (final segment in node.childrenNamed('trkseg')) {
          final points = [
            for (final p in segment.childrenNamed('trkpt')) ?_gpxPoint(p),
          ];
          if (points.isEmpty) continue;
          part++;
          found.route(
            points,
            name: part == 1 || name.isEmpty ? name : '$name $part',
          );
        }
    }
  }
}

// KML

final _whiteSpace = RegExp(r'\s+');

/// The points in a KML `coordinates` text: `lon,lat[,alt]` tuples with
/// white space between them. Ones that make no sense are left out.
List<PlacePoint> _kmlPoints(String? text) {
  if (text == null) return const [];
  final out = <PlacePoint>[];
  // The numbers of the tuple being read. White space next to a comma
  // doesn't end a tuple, so `1, 2` is one. Read piece by piece, in one
  // pass, so no text however odd takes long.
  var parts = <String>[];
  var afterComma = false;
  void finish() {
    if (parts.length >= 2) {
      final lon = _number(parts[0]);
      final lat = _number(parts[1]);
      if (lat != null && lon != null && validCoordinates(lat, lon)) {
        out.add(
          PlacePoint(
            lat,
            lon,
            elevation: parts.length > 2 ? _number(parts[2]) : null,
          ),
        );
      }
    }
    parts = <String>[];
  }

  for (final piece in text.split(_whiteSpace)) {
    if (piece.isEmpty) continue;
    if (!afterComma && !piece.startsWith(',')) finish();
    for (final number in piece.split(',')) {
      // Only the first three are ever used.
      if (number.isNotEmpty && parts.length < 3) parts.add(number);
    }
    afterComma = piece.endsWith(',');
  }
  finish();
  return out;
}

void _kmlShape(XmlNode shape, String name, String note, _Found found) {
  switch (shape.name) {
    case 'point':
      final points = _kmlPoints(shape.childText('coordinates'));
      if (points.isEmpty) {
        found.skipped++;
      } else {
        final p = points.first;
        found.waypoint(
          p.latitude,
          p.longitude,
          elevation: p.elevation,
          name: name,
          note: note,
        );
      }
    case 'linestring':
      found.route(_kmlPoints(shape.childText('coordinates')), name: name);
    case 'polygon':
      // The outer edge only; holes are left out.
      final ring = shape.child('outerboundaryis')?.child('linearring');
      found.route(_kmlPoints(ring?.childText('coordinates')), name: name);
  }
}

void _readKml(XmlNode document, _Found found) {
  // One walk over the file. Each shape belongs to the placemark it is in;
  // a placemark inside another one isn't gone into.
  final waiting = <(XmlNode, ({String name, String note})?)>[(document, null)];
  while (waiting.isNotEmpty) {
    final (node, mark) = waiting.removeLast();
    if (mark != null) _kmlShape(node, mark.name, mark.note, found);
    for (var i = node.children.length - 1; i >= 0; i--) {
      final child = node.children[i];
      if (child.name != 'placemark') {
        waiting.add((child, mark));
      } else if (mark == null) {
        waiting.add((
          child,
          (
            name: child.childText('name') ?? '',
            note: child.childText('description') ?? '',
          ),
        ));
      }
    }
  }
}

// GeoJSON

const _geometryTypes = {
  'Point',
  'MultiPoint',
  'LineString',
  'MultiLineString',
  'Polygon',
  'MultiPolygon',
  'GeometryCollection',
};

bool _looksLikeGeoJson(Object? json) =>
    json is Map &&
    (json['type'] == 'Feature' ||
        json['type'] == 'FeatureCollection' ||
        _geometryTypes.contains(json['type']));

PlacePoint? _jsonPoint(Object? json) {
  if (json case [final num lon, final num lat, ...final rest]) {
    final latitude = lat.toDouble();
    final longitude = lon.toDouble();
    if (!validCoordinates(latitude, longitude)) return null;
    return PlacePoint(
      latitude,
      longitude,
      elevation: switch (rest) {
        [final num ele, ...] => ele.toDouble(),
        _ => null,
      },
    );
  }
  return null;
}

List<PlacePoint> _jsonLine(Object? json) => [
  if (json is List)
    for (final entry in json) ?_jsonPoint(entry),
];

String _property(Object? properties, List<String> keys) {
  if (properties is! Map) return '';
  for (final key in keys) {
    if (properties[key] case final String value when value.trim().isNotEmpty) {
      return value;
    }
  }
  return '';
}

void _readGeoJson(
  Object? json,
  _Found found, {
  required String name,
  required String note,
  required int depth,
}) {
  // Collections inside collections only go so deep.
  if (json is! Map || depth > 32) return;
  void point(Object? coordinates) {
    final p = _jsonPoint(coordinates);
    found.waypoint(
      p?.latitude,
      p?.longitude,
      elevation: p?.elevation,
      name: name,
      note: note,
    );
  }

  final coordinates = json['coordinates'];
  switch (json['type']) {
    case 'FeatureCollection':
      if (json['features'] case final List<Object?> features) {
        for (final feature in features) {
          _readGeoJson(feature, found, name: '', note: '', depth: depth + 1);
        }
      }
    case 'Feature':
      final properties = json['properties'];
      _readGeoJson(
        json['geometry'],
        found,
        name: _property(properties, const ['name', 'title']),
        note: _property(properties, const ['description', 'desc']),
        depth: depth + 1,
      );
    case 'GeometryCollection':
      if (json['geometries'] case final List<Object?> geometries) {
        for (final geometry in geometries) {
          _readGeoJson(
            geometry,
            found,
            name: name,
            note: note,
            depth: depth + 1,
          );
        }
      }
    case 'Point':
      point(coordinates);
    case 'MultiPoint':
      if (coordinates is List) coordinates.forEach(point);
    case 'LineString':
      found.route(_jsonLine(coordinates), name: name);
    case 'MultiLineString':
      if (coordinates is List) {
        for (final line in coordinates) {
          found.route(_jsonLine(line), name: name);
        }
      }
    case 'Polygon':
      // The outer edge only; holes are left out.
      found.route(
        _jsonLine(coordinates is List ? coordinates.firstOrNull : null),
        name: name,
      );
    case 'MultiPolygon':
      if (coordinates is List) {
        for (final polygon in coordinates) {
          found.route(
            _jsonLine(polygon is List ? polygon.firstOrNull : null),
            name: name,
          );
        }
      }
  }
}

// Writing

/// A number with up to six decimal places and no trailing zeros, never in
/// the 1e-7 style some readers refuse.
String _plain(double value) {
  var text = value.toStringAsFixed(6);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  }
  return text == '-0' ? '0' : text;
}

/// [waypoints] and [routes] as a file of the given [format].
String writePlaces(
  PlacesFormat format, {
  List<Waypoint> waypoints = const [],
  List<PlaceRoute> routes = const [],
}) => switch (format) {
  PlacesFormat.gpx => _writeGpx(waypoints, routes),
  PlacesFormat.kml => _writeKml(waypoints, routes),
  PlacesFormat.geoJson => _writeGeoJson(waypoints, routes),
};

String _writeGpx(List<Waypoint> waypoints, List<PlaceRoute> routes) {
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<gpx version="1.1" creator="NOTORYX Independent" '
      'xmlns="http://www.topografix.com/GPX/1/1">',
    );
  for (final w in waypoints) {
    out.writeln(
      '  <wpt lat="${_plain(w.latitude)}" lon="${_plain(w.longitude)}">',
    );
    if (w.elevation case final ele?) {
      out.writeln('    <ele>${_plain(ele)}</ele>');
    }
    out.writeln('    <name>${escapeXml(w.name)}</name>');
    if (w.note.isNotEmpty) {
      out.writeln('    <desc>${escapeXml(w.note)}</desc>');
    }
    out.writeln('  </wpt>');
  }
  for (final r in routes) {
    out
      ..writeln('  <rte>')
      ..writeln('    <name>${escapeXml(r.name)}</name>');
    for (final p in r.points) {
      final at = 'lat="${_plain(p.latitude)}" lon="${_plain(p.longitude)}"';
      if (p.elevation case final ele?) {
        out.writeln('    <rtept $at><ele>${_plain(ele)}</ele></rtept>');
      } else {
        out.writeln('    <rtept $at/>');
      }
    }
    out.writeln('  </rte>');
  }
  out.writeln('</gpx>');
  return out.toString();
}

String _kmlTuple(PlacePoint p) => [
  _plain(p.longitude),
  _plain(p.latitude),
  if (p.elevation case final ele?) _plain(ele),
].join(',');

String _writeKml(List<Waypoint> waypoints, List<PlaceRoute> routes) {
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<kml xmlns="http://www.opengis.net/kml/2.2">')
    ..writeln('  <Document>');
  for (final w in waypoints) {
    out
      ..writeln('    <Placemark>')
      ..writeln('      <name>${escapeXml(w.name)}</name>');
    if (w.note.isNotEmpty) {
      out.writeln('      <description>${escapeXml(w.note)}</description>');
    }
    out
      ..writeln(
        '      <Point><coordinates>${_kmlTuple(w.point)}</coordinates></Point>',
      )
      ..writeln('    </Placemark>');
  }
  for (final r in routes) {
    out
      ..writeln('    <Placemark>')
      ..writeln('      <name>${escapeXml(r.name)}</name>')
      ..writeln('      <LineString>')
      ..writeln(
        '        <coordinates>${r.points.map(_kmlTuple).join(' ')}'
        '</coordinates>',
      )
      ..writeln('      </LineString>')
      ..writeln('    </Placemark>');
  }
  out
    ..writeln('  </Document>')
    ..writeln('</kml>');
  return out.toString();
}

List<double> _jsonTuple(PlacePoint p) => [
  p.longitude,
  p.latitude,
  ?p.elevation,
];

String _writeGeoJson(List<Waypoint> waypoints, List<PlaceRoute> routes) =>
    const JsonEncoder.withIndent(' ').convert({
      'type': 'FeatureCollection',
      'features': [
        for (final w in waypoints)
          {
            'type': 'Feature',
            'properties': {
              'name': w.name,
              if (w.note.isNotEmpty) 'description': w.note,
            },
            'geometry': {'type': 'Point', 'coordinates': _jsonTuple(w.point)},
          },
        for (final r in routes)
          {
            'type': 'Feature',
            'properties': {'name': r.name},
            'geometry': {
              'type': 'LineString',
              'coordinates': [for (final p in r.points) _jsonTuple(p)],
            },
          },
      ],
    });

/// A file name made from [name] that every phone and computer accepts.
String placesFileName(String name, PlacesFormat format) {
  final safe = name
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return '${safe.isEmpty ? 'places' : safe}.${format.extension}';
}

/// Asks for a file to read places from and gives its bytes, or null if the
/// person backed out. A file over [maxPlacesInput] comes back as that many
/// bytes plus one, unread, so it's refused. Tests replace this.
final placesFilePickerProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => () async {
    final file = await FilePicker.pickFile(
      dialogTitle: ref.read(appL10nProvider).pdevChooseFile,
    );
    if (file == null) return null;
    if ((await file.length() ?? 0) > maxPlacesInput) {
      return Uint8List(maxPlacesInput + 1);
    }
    return file.readAsBytes();
  },
);

/// Keeps what was [read], giving things with no name [waypointName] or
/// [routeName], and says how many went in and how many were left out.
Future<PlacesAdded> importPlaces(
  PlacesEditor editor,
  PlacesRead read, {
  required String waypointName,
  required String routeName,
}) => editor.addAll(
  waypoints: [
    for (final w in read.waypoints)
      w.name.isNotEmpty
          ? w
          : Waypoint(
              name: waypointName,
              latitude: w.latitude,
              longitude: w.longitude,
              elevation: w.elevation,
              note: w.note,
            ),
  ],
  routes: [
    for (final r in read.routes)
      r.name.isNotEmpty ? r : PlaceRoute(name: routeName, points: r.points),
  ],
  alreadySkipped: read.skipped,
);
