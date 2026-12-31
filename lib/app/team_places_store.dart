/// Connects team setup to the waypoints and routes kept on this phone.
library;

import 'places.dart';
import 'team_bundle.dart';

/// The phone's own waypoints and routes, as team setup shares and receives
/// them. Receiving follows the same rules as any import: a place that is
/// here already is skipped, and the lists stop at their limits.
final class SavedTeamPlaces implements TeamPlaces {
  const SavedTeamPlaces(this._editor);

  final PlacesEditor _editor;

  @override
  Future<({List<TeamWaypoint> waypoints, List<TeamRoute> routes})>
  read() async {
    final places = await _editor.all();
    return (
      waypoints: <TeamWaypoint>[
        for (final w in places.waypoints)
          (
            name: w.name,
            lat: w.point.latitude,
            lon: w.point.longitude,
            ele: w.point.elevation,
            note: w.note,
          ),
      ],
      routes: <TeamRoute>[
        for (final r in places.routes)
          (
            name: r.name,
            points: [
              for (final p in r.points) (lat: p.latitude, lon: p.longitude),
            ],
          ),
      ],
    );
  }

  @override
  Future<int> add({
    required List<TeamWaypoint> waypoints,
    required List<TeamRoute> routes,
  }) async {
    final added = await _editor.addAll(
      waypoints: [
        for (final w in waypoints)
          if (_onEarth(w.lat, w.lon))
            Waypoint(
              name: w.name,
              latitude: w.lat,
              longitude: w.lon,
              elevation: w.ele,
              note: w.note,
            ),
      ],
      routes: [
        for (final r in routes)
          if ([
                for (final p in r.points)
                  if (_onEarth(p.lat, p.lon)) PlacePoint(p.lat, p.lon),
              ]
              case final points when points.length >= 2)
            PlaceRoute(name: r.name, points: points),
      ],
    );
    return added.waypoints + added.routes;
  }
}

bool _onEarth(double lat, double lon) =>
    lat.isFinite && lon.isFinite && lat.abs() <= 90 && lon.abs() <= 180;
