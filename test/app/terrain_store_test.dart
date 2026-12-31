import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/elevation.dart';
import 'package:notoryx_core/app/terrain_coverage.dart';
import 'package:notoryx_core/app/terrain_store.dart';
import 'package:notoryx_core/app/terrain_survey.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/fake_elevation.dart';

void main() {
  late MeshDatabase db;
  late ElevationFetch fetch;
  late List<ProviderContainer> opened;

  setUp(() {
    db = MeshDatabase.inMemory();
    fetch = flatGround;
    opened = [];
  });
  tearDown(() async {
    for (final c in opened) {
      c.dispose();
    }
    await db.close();
  });

  /// The app as it starts, on the same stored data each time.
  ProviderContainer start() {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        connectionProvider.overrideWith(NoRadio.new),
        elevationFetchProvider.overrideWithValue((p, s) => fetch(p, s)),
        elevationWaitProvider.overrideWithValue((_) async {}),
        coverageWorkerProvider.overrideWithValue(
          (question) async => estimateCoverage(question),
        ),
      ],
    );
    opened.add(c);
    c
      ..listen(keptSpotsProvider, (_, _) {})
      ..listen(addedPointsProvider, (_, _) {})
      ..listen(terrainChoicesProvider, (_, _) {})
      ..listen(terrainSurveyProvider, (_, _) {})
      ..listen(coverageEstimateProvider, (_, _) {})
      ..listen(ratedSpotsProvider, (_, _) {});
    return c;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  final ground = List<double?>.filled(
    coverageDirections * coverageSteps + 1,
    12.34,
  )..[5] = null;
  const at = LatLng(40, -75);

  Future<KeepOutcome> keep(
    ProviderContainer c, {
    double height = 5,
    double radius = 10000,
  }) => c
      .read(keptSpotsProvider.notifier)
      .keep(at: at, height: height, radius: radius, ground: ground);

  test('choices are remembered, and nonsense isn’t', () async {
    final c = start();
    await settle();
    c
        .read(terrainChoicesProvider.notifier)
        .use(
          const TerrainChoices(
            coverageHeight: 20,
            coverageRadius: 40000,
            air: AirBend.none,
            losHeightA: 12,
            losHeightB: 0,
          ),
        );
    await settle();
    final later = start();
    await settle();
    final choices = later.read(terrainChoicesProvider);
    expect(choices.coverageHeight, 20);
    expect(choices.coverageRadius, 40000);
    expect(choices.air, AirBend.none);
    expect(choices.losHeightA, 12);
    expect(choices.losHeightB, 0);

    for (final bad in ['{', '[]', '{"height":3,"radius":-1,"air":"x"}']) {
      final fallback = TerrainChoices.fromJson(bad);
      expect(fallback.coverageHeight, 5);
      expect(fallback.coverageRadius, 10000);
      expect(fallback.air.factor, closeTo(4 / 3, 1e-9));
    }
  });

  test(
    'the same place can be kept at two heights, not twice the same',
    () async {
      final c = start();
      expect(await keep(c), KeepOutcome.kept);
      expect(await keep(c, height: 20), KeepOutcome.kept);
      expect(await keep(c), KeepOutcome.already);
      expect(await keep(c, radius: 5000), KeepOutcome.kept);
      expect(await keep(c, height: 40), KeepOutcome.kept);
      expect(await keep(c, height: 2), KeepOutcome.full);
      await settle();
      expect(
        [for (final s in c.read(keptSpotsProvider).value!) s.letter],
        ['A', 'B', 'C', 'D'],
      );
      // A freed letter is used again.
      await c.read(keptSpotsProvider.notifier).remove('B');
      expect(await keep(c, height: 2), KeepOutcome.kept);

      final later = start();
      await settle();
      final spots = later.read(keptSpotsProvider).value!;
      expect([for (final s in spots) s.letter], ['A', 'C', 'D', 'B']);
      expect(spots.first.at, at);
      expect(spots.first.ground[0], 12.3);
      expect(spots.first.ground[5], isNull);
      expect(later.read(ratedSpotsProvider).value, hasLength(4));
    },
  );

  test('damaged kept spots are left out', () async {
    await MeshStore(db).saveSetting(
      keptSpotsKey,
      '[{"letter":"A","lat":1,"lon":2,"height":5,"radius":10,"ground":[1]},'
      '{"lat":900},7]',
    );
    final c = start();
    await settle();
    expect(c.read(keptSpotsProvider).value, isEmpty);
  });

  test('points are named by number, renamed, and all removed', () async {
    final c = start();
    final points = c.read(addedPointsProvider.notifier);
    String name(int n) => 'Point $n';
    final first = await points.add(at, name);
    final second = await points.add(const LatLng(41, -75), name);
    expect(first, isNot(second));
    await points.rename(first!, '  Ridge  ');
    await points.rename(second!, '   ');
    await settle();
    expect(
      [for (final p in c.read(addedPointsProvider).value!) p.name],
      ['Ridge', 'Point 2'],
    );
    for (var i = 0; i < maxAddedPoints; i++) {
      await points.add(at, name);
    }
    expect(await points.add(at, name), isNull);
    await points.clear();
    await settle();
    expect(c.read(addedPointsProvider).value, isEmpty);
  });

  test('a removed point’s id is never given to another', () async {
    final c = start();
    final points = c.read(addedPointsProvider.notifier);
    String name(int n) => 'Point $n';
    await points.add(at, name);
    final second = await points.add(at, name);
    await points.remove(second!);
    final third = await points.add(at, name);
    await points.clear();
    final fourth = await points.add(at, name);
    expect({second, third, fourth}, hasLength(3));
    await settle();
    expect(c.read(addedPointsProvider).value!.single.name, 'Point 1');
  });

  test('under the cover nothing stored shows, and nothing is stored', () async {
    final c = start();
    await keep(c);
    await c.read(addedPointsProvider.notifier).add(at, (n) => 'Point $n');
    c.read(terrainSurveyProvider.notifier).pick(at);
    await c.read(terrainSurveyProvider.notifier).estimate();
    await settle();
    expect(c.read(coverageEstimateProvider).value, isNotNull);

    c.read(coverModeProvider.notifier).raise();
    await settle();
    expect(c.read(keptSpotsProvider).value, isEmpty);
    expect(c.read(ratedSpotsProvider).value, isEmpty);
    expect(c.read(addedPointsProvider).value, isEmpty);
    expect(c.read(terrainSurveyProvider).picked, isNull);
    expect(c.read(coverageEstimateProvider).value, isNull);
    // The tool still works as in an app with nothing in it.
    expect(await keep(c, height: 40), KeepOutcome.kept);
    await settle();
    expect(c.read(keptSpotsProvider).value, hasLength(1));

    c.read(coverModeProvider.notifier).drop();
    await settle();
    expect(c.read(keptSpotsProvider).value!.single.height, 5);
    expect(c.read(addedPointsProvider).value, hasLength(1));
  });

  test('a new height is worked out without fetching again', () async {
    var requests = 0;
    fetch = (points, stop) {
      requests++;
      return flatGround(points, stop);
    };
    final c = start();
    await settle();
    final survey = c.read(terrainSurveyProvider.notifier)..setRadius(40000);
    await survey.estimate();
    expect(requests, 0, reason: 'there’s no spot yet');
    survey.pick(at);
    await survey.estimate();
    await settle();
    expect(requests, 11);
    final low = c.read(coverageEstimateProvider).value!.estimate.farthest;
    c
        .read(terrainChoicesProvider.notifier)
        .use(c.read(terrainChoicesProvider).copyWith(coverageHeight: 40));
    await settle();
    expect(
      c.read(coverageEstimateProvider).value!.estimate.farthest,
      greaterThan(low),
    );
    expect(requests, 11);
    // Another distance needs other ground.
    survey.setRadius(5000);
    expect(c.read(terrainSurveyProvider).ground, isNull);
  });

  test('a failure is shown and never leaves it busy', () async {
    final c = start();
    final survey = c.read(terrainSurveyProvider.notifier)..pick(at);
    fetch = noInternet;
    await survey.estimate();
    expect(c.read(terrainSurveyProvider).busy, isFalse);
    expect(c.read(terrainSurveyProvider).problem, ElevationProblem.offline);
    fetch = (_, _) async => throw StateError('surprise');
    await survey.estimate();
    expect(c.read(terrainSurveyProvider).busy, isFalse);
    expect(c.read(terrainSurveyProvider).problem, isNotNull);
    fetch = flatGround;
    await survey.estimate();
    expect(c.read(terrainSurveyProvider).problem, isNull);
    expect(c.read(terrainSurveyProvider).ground, isNotNull);
  });

  test('stopping, or picking another spot, drops the old look-up', () async {
    final c = start();
    final survey = c.read(terrainSurveyProvider.notifier)..pick(at);
    final running = survey.estimate();
    expect(c.read(terrainSurveyProvider).busy, isTrue);
    survey.cancel();
    expect(c.read(terrainSurveyProvider).busy, isFalse);
    await running;
    expect(c.read(terrainSurveyProvider).ground, isNull);
    expect(c.read(terrainSurveyProvider).problem, isNull);

    final old = survey.estimate();
    survey.pick(const LatLng(50, 10));
    await old;
    expect(c.read(terrainSurveyProvider).picked, const LatLng(50, 10));
    expect(c.read(terrainSurveyProvider).ground, isNull);
  });

  test('a kept spot comes back without the internet', () async {
    final c = start();
    await keep(c, height: 20, radius: 5000);
    await settle();
    fetch = noInternet;
    c
        .read(terrainSurveyProvider.notifier)
        .show(c.read(keptSpotsProvider).value!.single);
    await settle();
    expect(c.read(terrainChoicesProvider).coverageHeight, 20);
    expect(c.read(terrainChoicesProvider).coverageRadius, 5000);
    expect(c.read(coverageEstimateProvider).value, isNotNull);
  });
}
