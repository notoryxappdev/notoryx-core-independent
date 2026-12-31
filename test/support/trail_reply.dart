import 'dart:convert';
import 'dart:typed_data';

import 'package:notoryx_core/app/trail_data.dart';

/// A way as the map data service sends it, through [points] of latitude and
/// longitude. A null point is one the service left out.
Map<String, Object?> way(
  int id,
  List<(double, double)?> points, {
  Map<String, String> tags = const {'highway': 'path'},
}) => {
  'type': 'way',
  'id': id,
  'geometry': [
    for (final p in points) p == null ? null : {'lat': p.$1, 'lon': p.$2},
  ],
  'tags': tags,
};

/// A named place as the service sends it.
Map<String, Object?> node(
  int id,
  double lat,
  double lon,
  Map<String, String> tags,
) => {'type': 'node', 'id': id, 'lat': lat, 'lon': lon, 'tags': tags};

/// The service's whole answer.
Uint8List trailReply(List<Object?> elements, {String? remark}) => utf8.encode(
  jsonEncode({
    'version': 0.6,
    'generator': 'a "test" with [brackets] and {braces}',
    'elements': elements,
    'remark': ?remark,
  }),
);

/// Trails through the given lines of latitude and longitude.
TrailLines trailLines(List<List<(double, double)>> lines) {
  final builder = TrailLinesBuilder();
  for (final line in lines) {
    builder.add([
      for (final (lat, lon) in line)
        ((lat * trailUnits).round(), (lon * trailUnits).round()),
    ]);
  }
  return builder.build();
}
