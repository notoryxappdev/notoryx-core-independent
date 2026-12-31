import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/elevation.dart';
import 'package:notoryx_core/app/line_of_sight.dart';
import 'package:notoryx_core/app/range_rings.dart';
import 'package:notoryx_core/app/terrain_profile.dart';
import 'package:notoryx_core/app/terrain_store.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/fake_elevation.dart';

void main() {
  test('longer paths are looked at in more places', () {
    expect(losSamples(1999), 21);
    expect(losSamples(2000), 41);
    expect(losSamples(9999), 41);
    expect(losSamples(10000), 81);
  });

  test(
    'the points along a path are evenly spaced, across the date line too',
    () {
      const a = LatLng(10, 179.95), b = LatLng(10.02, -179.97);
      final path = losPath(a, b);
      expect(path, hasLength(41));
      expect(path.first, a);
      expect(path.last, b);
      final step = metresBetween(a, b) / 40;
      for (var i = 1; i < path.length; i++) {
        expect(metresBetween(path[i - 1], path[i]), closeTo(step, 1));
      }
    },
  );

  test('points in one place, or too far apart, aren’t checked', () {
    const a = LatLng(10, 10);
    expect(losDistance(a, a), LosDistance.tooClose);
    expect(losDistance(a, const LatLng(10.1, 10)), LosDistance.fine);
    expect(losDistance(a, const LatLng(20, 10)), LosDistance.tooFar);
  });

  test('status goes by the room over the ground between the ends', () {
    LosStatus status(List<double?> ground, {double height = 5}) => losStatus(
      analyseProfile(
        elevations: ground,
        totalMetres: 1000,
        startHeight: height,
        endHeight: height,
        mhz: 915,
      ),
    );
    // Five metre antennas on two rises: clear, though the ends themselves
    // have only five metres of room.
    expect(status([20, 0, 0, 0, 20]), LosStatus.clear);
    expect(status([0, 0, 0, 0, 0]), LosStatus.marginal);
    expect(status([0, 0, 9, 0, 0]), LosStatus.blocked);
    expect(status([20, 0, null, 0, 20]), LosStatus.unknown);
    expect(status([20, 60, null, 0, 20]), LosStatus.blocked);
    expect(status([null, 0, 0]), LosStatus.unknown);
  });

  group('picking two points', () {
    late MeshDatabase db;
    late ProviderContainer c;
    late ElevationFetch fetch;
    var requests = 0;

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 60));

    setUp(() async {
      db = MeshDatabase.inMemory();
      requests = 0;
      fetch = flatGround;
      c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(NoRadio.new),
          elevationFetchProvider.overrideWithValue((points, stop) {
            requests++;
            return fetch(points, stop);
          }),
          elevationWaitProvider.overrideWithValue((_) async {}),
        ],
      );
      c
        ..listen(losEndsProvider, (_, _) {})
        ..listen(losCheckProvider, (_, _) {});
      final points = c.read(addedPointsProvider.notifier);
      for (var i = 0; i < 3; i++) {
        await points.add(LatLng(40 + i / 20, -75), (n) => 'Point $n');
      }
      await settle();
    });
    tearDown(() async {
      c.dispose();
      await db.close();
    });

    (String?, String?) ends() {
      final (:a, :b) = c.read(losEndsProvider);
      return (a?.name, b?.name);
    }

    test('starts with the first two, and sends nothing by itself', () async {
      expect(ends(), ('Point 1', 'Point 2'));
      expect(requests, 0);
      await c.read(losCheckProvider.notifier).check();
      expect(requests, 1);
      expect(c.read(losCheckProvider).ground!.ground, hasLength(41));
    });

    test('two taps check, a third starts a new pair', () async {
      final los = c.read(losCheckProvider.notifier);
      await los.tap('added:3');
      expect(ends(), ('Point 3', null));
      expect(requests, 0);
      await los.tap('added:3');
      expect(ends(), ('Point 3', null));
      await los.tap('added:1');
      expect(ends(), ('Point 3', 'Point 1'));
      expect(c.read(losCheckProvider).ground, isNotNull);
      await los.tap('added:2');
      expect(ends(), ('Point 2', null));
      expect(c.read(losCheckProvider).ground, isNull);
    });

    test('choosing the other end’s point swaps them', () async {
      final los = c.read(losCheckProvider.notifier);
      await los.tap('added:1');
      await los.tap('added:2');
      await los.choose('added:2', first: true);
      expect(ends(), ('Point 2', 'Point 1'));
    });

    test('the first one chosen leaves the other end open', () async {
      final los = c.read(losCheckProvider.notifier);
      await los.choose('added:3', first: false);
      expect(ends(), (null, 'Point 3'));
      expect(requests, 0);
      await los.choose('added:1', first: true);
      expect(ends(), ('Point 1', 'Point 3'));
      expect(requests, 1);
    });

    test('findings go when an end is removed or replaced', () async {
      final los = c.read(losCheckProvider.notifier);
      final points = c.read(addedPointsProvider.notifier);
      await los.tap('added:1');
      await los.tap('added:3');
      expect(c.read(losGroundProvider), isNotNull);
      await points.remove('3');
      await settle();
      expect(c.read(losGroundProvider), isNull);
      // A new point has the name, but isn't the one that was checked.
      final added = await points.add(const LatLng(41, -75), (n) => 'Point $n');
      await settle();
      expect(added, isNot('3'));
      expect(ends(), ('Point 1', null));
      expect(c.read(losGroundProvider), isNull);
    });

    test('findings go when an end has moved', () async {
      await c.read(losCheckProvider.notifier).check();
      expect(c.read(losGroundProvider), isNotNull);
      await c
          .read(addedPointsProvider.notifier)
          .change(
            (all) => [
              for (final p in all)
                p.id == '2'
                    ? (id: p.id, name: p.name, at: const LatLng(40.2, -75))
                    : p,
            ],
          );
      await settle();
      expect(ends(), ('Point 1', 'Point 2'));
      expect(c.read(losGroundProvider), isNull);
    });

    test('a failure is told, and trying again works', () async {
      fetch = noInternet;
      final los = c.read(losCheckProvider.notifier);
      await los.check();
      expect(c.read(losCheckProvider).problem, ElevationProblem.offline);
      expect(c.read(losCheckProvider).busy, isFalse);
      fetch = flatGround;
      await los.check();
      expect(c.read(losCheckProvider).problem, isNull);
      expect(c.read(losCheckProvider).ground, isNotNull);
    });

    test('stopping leaves it ready to check again', () async {
      final los = c.read(losCheckProvider.notifier);
      final running = los.check();
      expect(c.read(losCheckProvider).busy, isTrue);
      los.cancel();
      await running;
      expect(c.read(losCheckProvider).busy, isFalse);
      expect(c.read(losCheckProvider).ground, isNull);
      expect(ends(), ('Point 1', 'Point 2'));
    });

    test('a point that’s removed is no longer an end', () async {
      final los = c.read(losCheckProvider.notifier);
      await los.tap('added:1');
      await los.tap('added:2');
      await c.read(addedPointsProvider.notifier).remove('1');
      await settle();
      expect(ends(), (null, 'Point 2'));
      await los.tap('added:3');
      expect(ends(), ('Point 3', null));
    });
  });
}
