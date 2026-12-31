import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/places_io.dart';
import 'package:notoryx_core/app/team_bundle.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = MeshDatabase.inMemory();
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('team setup shares the saved waypoints and routes', () async {
    final editor = container.read(placesEditorProvider);
    await editor.addWaypoint(
      Waypoint(
        name: 'Ridge camp',
        latitude: 46.5,
        longitude: 8.25,
        elevation: 2100,
        note: 'Water nearby',
      ),
    );
    await editor.addRoute(
      PlaceRoute(
        name: 'Way up',
        points: [PlacePoint(46.5, 8.25), PlacePoint(46.51, 8.26)],
      ),
    );

    final shared = await container.read(teamPlacesProvider).read();
    expect(shared.waypoints.single, (
      name: 'Ridge camp',
      lat: 46.5,
      lon: 8.25,
      ele: 2100.0,
      note: 'Water nearby',
    ));
    expect(shared.routes.single.name, 'Way up');
    expect(shared.routes.single.points, [
      (lat: 46.5, lon: 8.25),
      (lat: 46.51, lon: 8.26),
    ]);
  });

  test(
    'received places are saved once, and broken ones are left out',
    () async {
      final places = container.read(teamPlacesProvider);
      const camp = (
        name: 'Ridge camp',
        lat: 46.5,
        lon: 8.25,
        ele: null,
        note: '',
      );
      final first = await places.add(
        waypoints: [
          camp,
          (name: 'Nowhere', lat: 95.0, lon: 8.0, ele: null, note: ''),
          (
            name: 'Not a number',
            lat: double.nan,
            lon: 8.0,
            ele: null,
            note: '',
          ),
        ],
        routes: [
          (
            name: 'Way up',
            points: [(lat: 46.5, lon: 8.25), (lat: 46.51, lon: 8.26)],
          ),
          // One good point is not a route.
          (
            name: 'Too short',
            points: [(lat: 46.5, lon: 8.25), (lat: 200.0, lon: 8.26)],
          ),
        ],
      );
      expect(first, 2);

      final kept = await container.read(placesEditorProvider).all();
      expect([for (final w in kept.waypoints) w.name], ['Ridge camp']);
      expect([for (final r in kept.routes) r.name], ['Way up']);

      // The same code opened a second time adds nothing.
      expect(await places.add(waypoints: [camp], routes: const []), 0);
    },
  );

  test('only so many received places are looked at', () async {
    final places = container.read(teamPlacesProvider);
    const same = (name: 'Camp', lat: 46.5, lon: 8.25, ele: null, note: '');
    const late = (name: 'Late', lat: 47.0, lon: 9.0, ele: null, note: '');
    final added = await places.add(
      waypoints: [for (var i = 0; i < maxPlacesReadWaypoints; i++) same, late],
      routes: [
        for (var i = 0; i < maxPlacesReadRoutes; i++)
          (
            name: 'Loop',
            points: [(lat: 46.0, lon: 8.0), (lat: 46.1, lon: 8.1)],
          ),
        (name: 'Late', points: [(lat: 47.0, lon: 9.0), (lat: 47.1, lon: 9.1)]),
      ],
    );
    expect(added, 2);
    final kept = await container.read(placesEditorProvider).all();
    expect([for (final w in kept.waypoints) w.name], ['Camp']);
    expect([for (final r in kept.routes) r.name], ['Loop']);
  });
}
