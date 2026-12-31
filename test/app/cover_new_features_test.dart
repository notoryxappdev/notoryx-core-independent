import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/checklists.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/trip.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = MeshDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        radioKeyProvider.overrideWithValue('ab' * 32),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<T> latest<T>(StreamProvider<T> provider) async {
    final sub = container.listen(provider, (_, _) {});
    addTearDown(sub.close);
    await pumpEventQueue(times: 50);
    return container.read(provider).requireValue;
  }

  test('the cover holds back waypoints, routes and checklists', () async {
    await container
        .read(placesEditorProvider)
        .addWaypoint(
          Waypoint(name: 'Ridge camp', latitude: 46.5, longitude: 8.25),
        );
    await container
        .read(checklistEditorProvider)
        .saveList(Checklist(name: 'Packing', items: const ['Stove']));
    expect((await latest(placesProvider)).waypoints, hasLength(1));
    expect(await latest(checklistsProvider), hasLength(1));

    container.read(coverModeProvider.notifier).raise();
    expect((await latest(placesProvider)).isEmpty, isTrue);
    expect(await latest(checklistsProvider), isEmpty);
    expect(await latest(checklistRunsProvider), isEmpty);

    // Nothing was deleted: it is all back with the real PIN.
    container.read(coverModeProvider.notifier).drop();
    expect((await latest(placesProvider)).waypoints.single.name, 'Ridge camp');
    expect((await latest(checklistsProvider)).single.name, 'Packing');
  });

  test('the cover keeps dead zones off the map', () async {
    final key = 'ab' * 32;
    await container
        .read(tripStoreProvider(key))
        .add(
          TripLogEntry(
            at: DateTime.utc(2026, 12, 30, 9),
            kind: TripLogKind.deadZone,
            text: 'No signal in the gorge',
            position: const LatLng(46.5, 8.25),
          ),
        );
    final sub = container.listen(tripLogProvider(key), (_, _) {});
    addTearDown(sub.close);
    await pumpEventQueue(times: 50);
    expect(
      container.read(tripDeadZonesProvider).single.text,
      contains('gorge'),
    );

    container.read(coverModeProvider.notifier).raise();
    expect(container.read(tripDeadZonesProvider), isEmpty);
    container.read(coverModeProvider.notifier).drop();
    expect(container.read(tripDeadZonesProvider), hasLength(1));
  });
}
