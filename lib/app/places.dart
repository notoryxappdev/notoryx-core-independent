/// Waypoints and routes the person keeps on this phone. They belong to the
/// phone, not to one radio, and nothing here is sent over the mesh.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'place_post.dart';
import 'range_rings.dart' show metresBetween;

/// The most waypoints kept.
const maxWaypoints = 1000;

/// The most routes kept.
const maxRoutes = 100;

/// The most points one route keeps; longer lines are thinned evenly.
const maxRoutePoints = 200;

/// The longest name a waypoint or route can have.
const maxPlaceName = 60;

/// The longest note a waypoint can have.
const maxPlaceNote = 500;

/// Two waypoints with the same name closer than this are the same one.
const sameSpotMetres = 2.0;

const _waypointsKey = 'places:waypoints';
const _routesKey = 'places:routes';

/// Setting key; '0' when the map hides waypoints and routes.
const placesLayerKey = 'map.placesLayer';

double _round(double value, int places) {
  final scale = math.pow(10, places);
  return (value * scale).roundToDouble() / scale;
}

/// Whether [latitude] and [longitude] are a real place on Earth.
bool validCoordinates(double latitude, double longitude) =>
    latitude.isFinite &&
    longitude.isFinite &&
    latitude.abs() <= 90 &&
    longitude.abs() <= 180;

String _cut(String text, int length) {
  final trimmed = text.trim();
  if (trimmed.length <= length) return trimmed;
  // By whole characters, so an emoji is never cut in half.
  return String.fromCharCodes(trimmed.runes.take(length)).trim();
}

String _newId() => '${math.Random().nextInt(1 << 32)}';

/// A point with an optional height, as kept in a route.
final class PlacePoint {
  /// Coordinates are kept to six decimal places (about 10 cm) and the
  /// height to a tenth of a metre.
  PlacePoint(double latitude, double longitude, {double? elevation})
    : latitude = _round(latitude, 6),
      longitude = _round(longitude, 6),
      elevation = elevation == null || !elevation.isFinite
          ? null
          : _round(elevation, 1);

  final double latitude;
  final double longitude;

  /// Height above sea level in metres, when known.
  final double? elevation;

  LatLng get at => LatLng(latitude, longitude);

  @override
  bool operator ==(Object other) =>
      other is PlacePoint &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.elevation == elevation;

  @override
  int get hashCode => Object.hash(latitude, longitude, elevation);

  @override
  String toString() => 'PlacePoint($latitude, $longitude, $elevation)';
}

/// A named place.
final class Waypoint {
  /// Tidies what it's given: the name and note are trimmed and cut to
  /// length, and numbers are rounded as in [PlacePoint].
  Waypoint({
    required String name,
    required double latitude,
    required double longitude,
    double? elevation,
    String note = '',
    String? id,
  }) : id = id ?? _newId(),
       name = _cut(name, maxPlaceName),
       note = _cut(note, maxPlaceNote),
       point = PlacePoint(latitude, longitude, elevation: elevation);

  /// Stays the same when the waypoint is edited.
  final String id;
  final String name;
  final String note;

  /// Where it is.
  final PlacePoint point;

  double get latitude => point.latitude;
  double get longitude => point.longitude;
  double? get elevation => point.elevation;
  LatLng get at => point.at;

  /// Whether [other] is the same place under the same name.
  bool sameSpotAs(Waypoint other) =>
      other.name == name && metresBetween(at, other.at) <= sameSpotMetres;

  Map<String, Object?> _toJson() => {
    'id': id,
    'name': name,
    'lat': latitude,
    'lon': longitude,
    'ele': ?elevation,
    if (note.isNotEmpty) 'note': note,
  };

  static Waypoint? _fromJson(Object? json) {
    if (json
        case {
          'id': final String id,
          'name': final String name,
          'lat': final num lat,
          'lon': final num lon,
        }
        when validCoordinates(lat.toDouble(), lon.toDouble())) {
      return Waypoint(
        id: id,
        name: name,
        latitude: lat.toDouble(),
        longitude: lon.toDouble(),
        elevation: switch (json['ele']) {
          final num ele => ele.toDouble(),
          _ => null,
        },
        note: switch (json['note']) {
          final String note => note,
          _ => '',
        },
      );
    }
    return null;
  }

  @override
  String toString() => 'Waypoint($name, $point, $note)';
}

/// A named line of points, in order.
final class PlaceRoute {
  /// Tidies what it's given: the name is trimmed and cut to length and a
  /// line longer than [maxRoutePoints] is thinned.
  PlaceRoute({
    required String name,
    required List<PlacePoint> points,
    String? id,
  }) : id = id ?? _newId(),
       name = _cut(name, maxPlaceName),
       points = List.unmodifiable(thinEvenly(points, maxRoutePoints));

  /// Stays the same when the route is renamed.
  final String id;
  final String name;
  final List<PlacePoint> points;

  /// The length of the line in metres.
  double get metres {
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      total += metresBetween(points[i - 1].at, points[i].at);
    }
    return total;
  }

  /// Whether [other] has the same name and runs through the same points.
  bool sameLineAs(PlaceRoute other) {
    if (other.name != name || other.points.length != points.length) {
      return false;
    }
    for (var i = 0; i < points.length; i++) {
      if (metresBetween(points[i].at, other.points[i].at) > sameSpotMetres) {
        return false;
      }
    }
    return true;
  }

  Map<String, Object?> _toJson() => {
    'id': id,
    'name': name,
    'points': [
      for (final p in points) [p.latitude, p.longitude, ?p.elevation],
    ],
  };

  static PlaceRoute? _fromJson(Object? json) {
    if (json case {
      'id': final String id,
      'name': final String name,
      'points': final List<Object?> raw,
    }) {
      final points = [
        for (final entry in raw)
          if (entry case [final num lat, final num lon, ...final rest]
              when validCoordinates(lat.toDouble(), lon.toDouble()))
            PlacePoint(
              lat.toDouble(),
              lon.toDouble(),
              elevation: switch (rest) {
                [final num ele, ...] => ele.toDouble(),
                _ => null,
              },
            ),
      ];
      if (points.length < 2) return null;
      return PlaceRoute(id: id, name: name, points: points);
    }
    return null;
  }

  @override
  String toString() => 'PlaceRoute($name, ${points.length} points)';
}

/// At most [most] of [items], spread evenly, always with the first and the
/// last.
List<T> thinEvenly<T>(List<T> items, int most) {
  if (items.length <= most || most < 2) return items;
  final last = items.length - 1;
  return [
    for (var i = 0; i < most; i++) items[(i * last / (most - 1)).round()],
  ];
}

/// Everything kept: the waypoints and the routes, each in the order added.
final class Places {
  const Places({this.waypoints = const [], this.routes = const []});

  final List<Waypoint> waypoints;
  final List<PlaceRoute> routes;

  bool get isEmpty => waypoints.isEmpty && routes.isEmpty;
}

List<T> _decode<T>(String? raw, T? Function(Object? json) read) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  return [
    if (stored is List)
      for (final entry in stored) ?read(entry),
  ];
}

/// The waypoints and routes on this phone.
final placesProvider = StreamProvider<Places>(
  (ref) => uncovered(
    ref,
    const Places(),
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix('places:')
        .map(
          (settings) => Places(
            waypoints: _decode(settings['waypoints'], Waypoint._fromJson),
            routes: _decode(settings['routes'], PlaceRoute._fromJson),
          ),
        ),
  ),
);

/// Whether the map draws waypoints and routes. On until turned off; saved
/// on the phone, for every radio.
final placesLayerProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(placesLayerKey)
      .map((m) => m[''] != '0'),
);

/// Shows or hides waypoints and routes on the map.
Future<void> setPlacesLayer(MeshStore store, bool on) =>
    store.saveSetting(placesLayerKey, on ? '1' : '0');

/// What an import did.
typedef PlacesAdded = ({int waypoints, int routes, int skipped});

/// Changes the waypoints and routes.
final placesEditorProvider = Provider<PlacesEditor>(
  (ref) => PlacesEditor(ref.watch(storeProvider)),
);

/// Changes the waypoints and routes kept on this phone.
class PlacesEditor {
  PlacesEditor(this._store);

  final MeshStore _store;

  Future<void> _changeWaypoints(
    List<Waypoint> Function(List<Waypoint> waypoints) change,
  ) => _store.changeSetting(_waypointsKey, (raw) {
    final next = change(_decode(raw, Waypoint._fromJson));
    return next.isEmpty
        ? null
        : jsonEncode([for (final w in next) w._toJson()]);
  });

  Future<void> _changeRoutes(
    List<PlaceRoute> Function(List<PlaceRoute> routes) change,
  ) => _store.changeSetting(_routesKey, (raw) {
    final next = change(_decode(raw, PlaceRoute._fromJson));
    return next.isEmpty
        ? null
        : jsonEncode([for (final r in next) r._toJson()]);
  });

  /// Everything kept right now.
  Future<Places> all() async => Places(
    waypoints: _decode(await _store.setting(_waypointsKey), Waypoint._fromJson),
    routes: _decode(await _store.setting(_routesKey), PlaceRoute._fromJson),
  );

  /// Adds [waypoints] and [routes], leaving out ones already kept and ones
  /// there's no room for, and says how many of each went in. [alreadySkipped]
  /// is added to the count of those left out.
  Future<PlacesAdded> addAll({
    List<Waypoint> waypoints = const [],
    List<PlaceRoute> routes = const [],
    int alreadySkipped = 0,
  }) async {
    var addedWaypoints = 0;
    var addedRoutes = 0;
    if (waypoints.isNotEmpty) {
      await _changeWaypoints((kept) {
        final next = [...kept];
        addedWaypoints = 0;
        for (final w in waypoints) {
          if (next.length >= maxWaypoints || next.any(w.sameSpotAs)) continue;
          next.add(w);
          addedWaypoints++;
        }
        return next;
      });
    }
    if (routes.isNotEmpty) {
      await _changeRoutes((kept) {
        final next = [...kept];
        addedRoutes = 0;
        for (final r in routes) {
          if (r.points.length < 2 ||
              next.length >= maxRoutes ||
              next.any(r.sameLineAs)) {
            continue;
          }
          next.add(r);
          addedRoutes++;
        }
        return next;
      });
    }
    return (
      waypoints: addedWaypoints,
      routes: addedRoutes,
      skipped:
          alreadySkipped +
          waypoints.length -
          addedWaypoints +
          routes.length -
          addedRoutes,
    );
  }

  /// Adds one waypoint. False when the list is full or it's there already.
  Future<bool> addWaypoint(Waypoint waypoint) async =>
      (await addAll(waypoints: [waypoint])).waypoints == 1;

  /// Adds one route. False when the list is full, it's there already, or it
  /// has fewer than two points.
  Future<bool> addRoute(PlaceRoute route) async =>
      (await addAll(routes: [route])).routes == 1;

  /// Replaces the waypoint with [changed]'s id.
  Future<void> updateWaypoint(Waypoint changed) => _changeWaypoints(
    (kept) => [for (final w in kept) w.id == changed.id ? changed : w],
  );

  /// Removes a waypoint.
  Future<void> removeWaypoint(String id) => _changeWaypoints(
    (kept) => [
      for (final w in kept)
        if (w.id != id) w,
    ],
  );

  /// Puts a removed [waypoint] back where it was, at [index].
  Future<void> restoreWaypoint(Waypoint waypoint, int index) =>
      _changeWaypoints((kept) {
        if (kept.any((w) => w.id == waypoint.id)) return kept;
        return [...kept]..insert(index.clamp(0, kept.length), waypoint);
      });

  /// Gives a route a new name.
  Future<void> renameRoute(String id, String name) => _changeRoutes(
    (kept) => [
      for (final r in kept)
        r.id == id ? PlaceRoute(id: id, name: name, points: r.points) : r,
    ],
  );

  /// Removes a route.
  Future<void> removeRoute(String id) => _changeRoutes(
    (kept) => [
      for (final r in kept)
        if (r.id != id) r,
    ],
  );

  /// Puts a removed [route] back where it was, at [index].
  Future<void> restoreRoute(PlaceRoute route, int index) =>
      _changeRoutes((kept) {
        if (kept.any((r) => r.id == route.id)) return kept;
        return [...kept]..insert(index.clamp(0, kept.length), route);
      });
}

/// A latitude or longitude as typed, with a comma or a point; null when it
/// isn't a number.
double? typedCoordinate(String text) {
  final value = double.tryParse(text.trim().replaceAll(',', '.'));
  return value == null || !value.isFinite ? null : value;
}

final _coordinatesInBody = RegExp(
  r'(?:📍)?\s*-?\d{1,2}\.\d{3,},\s?-?\d{1,3}\.\d{3,}',
);

/// What a map showing the position in [body] is headed: the name of a shared
/// place, or who [sent] it.
String sharedPlaceLabel(String body, String sent) {
  final place = parsePlacePost(body);
  return place == null || place.tracked || place.label.isEmpty
      ? sent
      : place.label;
}

/// A name for the place shared in a chat message [body]: the words sent
/// with the position, or [fallback] when it came on its own.
String sharedPlaceName(String body, String fallback) {
  if (parsePlacePost(body) case final place?) {
    return place.label.isEmpty ? fallback : place.label;
  }
  final words = body
      .replaceFirst(_coordinatesInBody, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return words.isEmpty ? fallback : _cut(words, maxPlaceName);
}
