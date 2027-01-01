import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/map_download.dart';
import 'package:notoryx_core/app/offline_map_check.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  const bounds = <double>[-84, 35, -83, 36];

  test('a place is on the map inside its edges', () {
    expect(mapHolds(bounds, const LatLng(35.5, -83.5)), isTrue);
    expect(mapHolds(bounds, const LatLng(35, -84)), isTrue);
    expect(mapHolds(bounds, const LatLng(36.1, -83.5)), isFalse);
    expect(mapHolds(bounds, const LatLng(35.5, -82.9)), isFalse);
    // One that doesn't say where it is gets the benefit of the doubt.
    expect(mapHolds(null, const LatLng(0, 0)), isTrue);
    expect(mapHolds(const [1, 2], const LatLng(0, 0)), isTrue);
  });

  test('no areas is no map, and a failure is not known', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    Future<bool?> ask(Future<List<MapArea>> Function() areas) async {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          databaseProvider.overrideWithValue(db),
          mapAreasProvider.overrideWith((ref) => areas()),
        ],
      );
      addTearDown(container.dispose);
      return container.read(offlineMapProvider)(const LatLng(35.5, -83.5));
    }

    expect(await ask(() async => const []), isFalse);
    expect(await ask(() async => throw Exception('no folder')), isNull);
  });
}
