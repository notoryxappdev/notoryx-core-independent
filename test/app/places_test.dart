// The waypoints and routes kept on the phone: limits, duplicates, undo and
// the map switch.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/grid.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/places_io.dart';
import 'package:notoryx_core/app/shared_items.dart';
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
    container.listen(placesProvider, (_, _) {});
    container.listen(placesLayerProvider, (_, _) {});
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  PlacesEditor edit() => container.read(placesEditorProvider);

  Future<Places> places() async {
    await pumpEventQueue(times: 50);
    return container.read(placesProvider).requireValue;
  }

  Waypoint camp({String name = 'Camp', double lat = 46.5, double lon = 8.25}) =>
      Waypoint(name: name, latitude: lat, longitude: lon);

  PlaceRoute line(String name, {double from = 46}) => PlaceRoute(
    name: name,
    points: [PlacePoint(from, 8), PlacePoint(from + 0.1, 8.1)],
  );

  test('a waypoint is tidied when it is made', () {
    final w = Waypoint(
      name: '  ${'n' * 80}  ',
      latitude: 46.12345678,
      longitude: -8.98765432,
      elevation: 1820.44,
      note: ' ${'x' * 600} ',
    );
    expect(w.name.length, maxPlaceName);
    expect(w.note.length, maxPlaceNote);
    expect(w.latitude, 46.123457);
    expect(w.longitude, -8.987654);
    expect(w.elevation, 1820.4);
    expect(
      Waypoint(
        name: 'a',
        latitude: 1,
        longitude: 2,
        elevation: double.nan,
      ).elevation,
      isNull,
    );
    expect(decimalText(w.at), '46.12346, -8.98765');
  });

  test('coordinates are checked', () {
    expect(validCoordinates(90, 180), isTrue);
    expect(validCoordinates(-90, -180), isTrue);
    expect(validCoordinates(90.01, 0), isFalse);
    expect(validCoordinates(0, 180.5), isFalse);
    expect(validCoordinates(double.nan, 0), isFalse);
    expect(validCoordinates(0, double.infinity), isFalse);
    expect(typedCoordinate(' 46,5 '), 46.5);
    expect(typedCoordinate('-8.25'), -8.25);
    expect(typedCoordinate('north'), isNull);
    expect(typedCoordinate(''), isNull);
  });

  test('waypoints and routes are kept, in the order added', () async {
    expect((await places()).isEmpty, isTrue);
    expect(await edit().addWaypoint(camp()), isTrue);
    expect(await edit().addWaypoint(camp(name: 'Spring', lat: 46.6)), isTrue);
    expect(await edit().addRoute(line('Ridge')), isTrue);
    final kept = await places();
    expect(kept.waypoints.map((w) => w.name), ['Camp', 'Spring']);
    expect(kept.routes.single.name, 'Ridge');
    expect(kept.routes.single.points.length, 2);
    // Read again from the database, as after a restart.
    final again = await edit().all();
    expect(again.waypoints.map((w) => w.id), kept.waypoints.map((w) => w.id));
    expect(again.routes.single.points, kept.routes.single.points);
  });

  test('the same name within about 2 m is skipped', () async {
    await edit().addWaypoint(camp());
    // About 1.1 m north.
    expect(await edit().addWaypoint(camp(lat: 46.50001)), isFalse);
    // About 5.5 m north: a different place.
    expect(await edit().addWaypoint(camp(lat: 46.50005)), isTrue);
    // The same spot under another name is kept too.
    expect(await edit().addWaypoint(camp(name: 'Camp two')), isTrue);
    expect((await places()).waypoints.length, 3);
  });

  test('an import says how many went in and how many did not', () async {
    await edit().addWaypoint(camp());
    final added = await edit().addAll(
      waypoints: [
        camp(),
        camp(name: 'New'),
        camp(name: 'New'),
      ],
      routes: [
        line('Ridge'),
        line('Ridge'),
        PlaceRoute(name: 'Dot', points: [PlacePoint(1, 1)]),
      ],
      alreadySkipped: 4,
    );
    expect(added, (waypoints: 1, routes: 1, skipped: 8));
  });

  test('no more than 1,000 waypoints and 100 routes are kept', () async {
    final first = await edit().addAll(
      waypoints: [
        for (var i = 0; i < maxWaypoints + 5; i++)
          camp(name: 'W$i', lat: i / 100),
      ],
      routes: [
        for (var i = 0; i < maxRoutes + 3; i++) line('R$i', from: i / 10),
      ],
    );
    expect(first, (waypoints: maxWaypoints, routes: maxRoutes, skipped: 8));
    expect(await edit().addWaypoint(camp(name: 'One more')), isFalse);
    expect(await edit().addRoute(line('One more')), isFalse);
    final kept = await places();
    expect(kept.waypoints.length, maxWaypoints);
    expect(kept.routes.length, maxRoutes);
  });

  test('a long route is thinned to 200 points when it is made', () {
    final route = PlaceRoute(
      name: 'Long',
      points: [for (var i = 0; i < 5000; i++) PlacePoint(i / 10000, 0)],
    );
    expect(route.points.length, maxRoutePoints);
    expect(route.points.first, PlacePoint(0, 0));
    expect(route.points.last, PlacePoint(0.4999, 0));
  });

  test('a route knows its length', () {
    final route = PlaceRoute(
      name: 'North',
      points: [PlacePoint(0, 0), PlacePoint(0.01, 0), PlacePoint(0.02, 0)],
    );
    // 0.02° of latitude is about 2.22 km.
    expect(route.metres, closeTo(2224, 5));
  });

  test('edit, rename, delete and undo', () async {
    await edit().addAll(
      waypoints: [
        camp(name: 'A'),
        camp(name: 'B', lat: 1),
        camp(name: 'C', lat: 2),
      ],
      routes: [line('R1'), line('R2', from: 10)],
    );
    var kept = await places();
    final b = kept.waypoints[1];
    await edit().updateWaypoint(
      Waypoint(id: b.id, name: 'B2', latitude: 5, longitude: 6, note: 'moved'),
    );
    kept = await places();
    expect(kept.waypoints.map((w) => w.name), ['A', 'B2', 'C']);
    expect(kept.waypoints[1].note, 'moved');
    expect(kept.waypoints[1].id, b.id);

    final b2 = kept.waypoints[1];
    await edit().removeWaypoint(b2.id);
    expect((await places()).waypoints.map((w) => w.name), ['A', 'C']);
    await edit().restoreWaypoint(b2, 1);
    // Undoing twice doesn't make two.
    await edit().restoreWaypoint(b2, 1);
    expect((await places()).waypoints.map((w) => w.name), ['A', 'B2', 'C']);

    final r1 = kept.routes.first;
    await edit().renameRoute(r1.id, '  Renamed  ');
    expect((await places()).routes.map((r) => r.name), ['Renamed', 'R2']);
    await edit().removeRoute(r1.id);
    expect((await places()).routes.map((r) => r.name), ['R2']);
    await edit().restoreRoute(r1, 0);
    expect((await places()).routes.map((r) => r.name), ['R1', 'R2']);
  });

  test('deleting everything leaves nothing behind', () async {
    await edit().addWaypoint(camp());
    final id = (await places()).waypoints.single.id;
    await edit().removeWaypoint(id);
    expect((await places()).isEmpty, isTrue);
    expect(await MeshStore(db).setting('places:waypoints'), isNull);
  });

  test('saved data that is damaged is ignored, not a crash', () async {
    final store = MeshStore(db);
    await store.saveSetting('places:waypoints', '{not json');
    await store.saveSetting(
      'places:routes',
      '[{"id":"1","name":"Short","points":[[1,2]]},'
          '{"id":"2","name":"Ok","points":[[1,2],[3,4,50],["x",1],[99,999]]},'
          '7]',
    );
    final kept = await places();
    expect(kept.waypoints, isEmpty);
    expect(kept.routes.single.name, 'Ok');
    expect(kept.routes.single.points, [
      PlacePoint(1, 2),
      PlacePoint(3, 4, elevation: 50),
    ]);
  });

  test('things read with no name get the name they are given', () async {
    final read = readPlaces(
      '<gpx><wpt lat="1" lon="2"/><wpt lat="3" lon="4"><name>Named</name>'
      '</wpt><wpt lat="99" lon="0"/>'
      '<rte><rtept lat="1" lon="2"/><rtept lat="1.1" lon="2"/></rte></gpx>',
    ) as PlacesRead;
    final added = await importPlaces(
      edit(),
      read,
      waypointName: 'Waypoint',
      routeName: 'Route',
    );
    expect(added, (waypoints: 2, routes: 1, skipped: 1));
    final kept = await places();
    expect(kept.waypoints.map((w) => w.name), ['Waypoint', 'Named']);
    expect(kept.routes.single.name, 'Route');
    // Reading the same file again adds nothing.
    final again = await importPlaces(
      edit(),
      read,
      waypointName: 'Waypoint',
      routeName: 'Route',
    );
    expect(again, (waypoints: 0, routes: 0, skipped: 4));
  });

  test('the map shows places until that is turned off', () async {
    Future<bool> shown() async {
      await pumpEventQueue(times: 50);
      return container.read(placesLayerProvider).requireValue;
    }

    expect(await shown(), isTrue);
    await setPlacesLayer(MeshStore(db), false);
    expect(await shown(), isFalse);
    await setPlacesLayer(MeshStore(db), true);
    expect(await shown(), isTrue);
  });

  test('a place shared in a chat is named after the words sent with it', () {
    final shared = positionText(const LatLng(46.5, 8.25));
    expect(sharedPlaceName(shared, 'Sam'), 'Sam');
    expect(sharedPlaceName('$shared Ridge camp', 'Sam'), 'Ridge camp');
    expect(sharedPlaceName('Meet here $shared', 'Sam'), 'Meet here');
    expect(sharedPlaceName('46.50000,8.25000', 'Sam'), 'Sam');
    expect(
      sharedPlaceName('$shared ${'long ' * 40}', 'Sam').length,
      lessThanOrEqualTo(maxPlaceName),
    );
    // What a waypoint sends is read back as the same place.
    final w = camp(name: 'Ridge camp');
    final sent = '${positionText(w.at)} ${w.name}';
    expect(sharedPosition(sent), const LatLng(46.5, 8.25));
    expect(sharedPlaceName(sent, 'Sam'), 'Ridge camp');
  });
}
