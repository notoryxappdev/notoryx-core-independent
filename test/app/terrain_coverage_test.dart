import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/range_rings.dart' show metresBetween;
import 'package:notoryx_core/app/terrain_coverage.dart';
import 'package:notoryx_core/app/terrain_profile.dart';
import 'package:notoryx_core/app/terrain_store.dart';
import 'package:notoryx_core/app/terrain_survey.dart';

void main() {
  // One metre long waves keep the sums easy to do by hand.
  const oneMetreWave = 299.792458;
  const count = coverageDirections * coverageSteps;
  const budget = (
    mhz: 915.0,
    bandwidthKhz: 250.0,
    spreadingFactor: 10,
    txPowerDbm: 22,
  );

  CoverageEstimate estimate(
    List<double?> ground, {
    double height = 10,
    double radius = 3000,
    RadioBudget? radio,
  }) => estimateCoverage((
    ground: ground,
    radius: radius,
    antennaHeight: height,
    earthFactor: standardEarthFactor,
    budget: radio,
  ));

  /// Flat ground with [height] at step [step] of every direction.
  List<double?> ring(int step, double? height) => [
    0,
    for (var i = 0; i < count; i++)
      i % coverageSteps + 1 == step ? height : 0.0,
  ];

  group('worked by hand', () {
    test('free space loss', () {
      // 20·log10(10) + 20·log10(915) + 32.44 = 20 + 59.228 + 32.44
      expect(freeSpaceLoss(km: 10, mhz: 915), closeTo(111.668, 0.001));
      // Twice as far costs 6 dB.
      expect(
        freeSpaceLoss(km: 20, mhz: 915) - freeSpaceLoss(km: 10, mhz: 915),
        closeTo(6.021, 0.001),
      );
    });

    test('diffraction over one edge', () {
      // 10 × √(2 × 2000 ÷ (1 × 1000 × 1000)) = 0.63246
      expect(
        diffractionNumber(h: 10, d1: 1000, d2: 1000, mhz: oneMetreWave),
        closeTo(0.63246, 1e-5),
      );
      expect(edgeLoss(-1), 0);
      // An edge just touching the line costs about 6 dB.
      expect(edgeLoss(0), closeTo(6.03, 0.01));
      // 6.9 + 20·log10(√(0.9² + 1) + 0.9)
      expect(edgeLoss(1), closeTo(13.93, 0.01));
    });

    test('a single edge in open air costs what that edge costs', () {
      expect(
        terrainLoss([0, 10, 0], 1000, oneMetreWave),
        closeTo(edgeLoss(0.63246), 1e-3),
      );
      expect(terrainLoss([0, -500, 0], 1000, oneMetreWave), 0);
      expect(terrainLoss([0, 0], 1000, oneMetreWave), 0);
    });

    test('the worst edge on each side of the main one is added', () {
      // The middle edge is 100 over the line; each side one is 20 over the
      // line from its end to the top of the middle one.
      final v = diffractionNumber(
        h: 100,
        d1: 2000,
        d2: 2000,
        mhz: oneMetreWave,
      );
      final side = diffractionNumber(
        h: 20,
        d1: 1000,
        d2: 1000,
        mhz: oneMetreWave,
      );
      expect(
        terrainLoss([0, 70, 100, 70, 0], 1000, oneMetreWave),
        closeTo(edgeLoss(v) + 2 * edgeLoss(side), 1e-9),
      );
    });

    test('the weakest signal that can be read', () {
      // −174 + 53.979 + 6 − 15
      expect(
        sensitivityDbm(bandwidthKhz: 250, spreadingFactor: 10),
        closeTo(-129.02, 0.01),
      );
    });
  });

  test('points go round in rings, starting north', () {
    const origin = LatLng(40, -75);
    final points = coveragePoints(origin, 10000);
    expect(points, hasLength(1081));
    expect(points.first, origin);
    expect(metresBetween(origin, points[1]), closeTo(10000 / 30, 0.01));
    expect(points[1].latitude, greaterThan(40));
    expect(metresBetween(origin, points[30]), closeTo(10000, 0.01));
    // The tenth direction is due east.
    expect(points[1 + 9 * 30].longitude, greaterThan(-75));
    expect(points[1 + 9 * 30].latitude, closeTo(40, 1e-4));
  });

  test('flat ground close by is all in view', () {
    final e = estimate(ring(1, 0));
    expect(e.share(CoverageGrade.strong), 1);
    expect(e.farthest, 3000);
    expect(e.hasBudget, isFalse);
  });

  test('shares are of area, not of points', () {
    // A wall at step 15 hides everything behind it. What's in view is half
    // the points but only a quarter of the circle: 15² ÷ 30².
    final e = estimate(ring(15, 500));
    expect(e.share(CoverageGrade.strong), closeTo(0.25, 1e-9));
    expect(e.share(CoverageGrade.none), closeTo(0.75, 1e-9));
    expect(e.farthest, 1500);
  });

  test('the earth hides far ground from a low antenna', () {
    final low = estimate(ring(1, 0), height: 2, radius: 40000);
    final high = estimate(ring(1, 0), height: 40, radius: 40000);
    expect(low.farthest, lessThan(40000));
    expect(high.farthest, greaterThan(low.farthest));
    // √(2 × 4/3 × 6371000) × (√2 + √1.5) = 10.9 km for the two heights.
    expect(low.farthest, inInclusiveRange(9000, 11000));
  });

  test('missing ground is unknown, and so is what lies behind it', () {
    final e = estimate(ring(15, null));
    expect(e.grades[13], CoverageGrade.strong);
    expect(e.grades[14], CoverageGrade.unknown);
    expect(e.grades[15], CoverageGrade.unknown);
    // Everything from step 15 out: 1 − 14² ÷ 30².
    expect(e.share(CoverageGrade.unknown), closeTo(1 - 196 / 900, 1e-9));
    expect(e.share(CoverageGrade.none), 0);
    // Behind a wall that is known, it's hidden either way.
    final walled = ring(15, null);
    for (var i = 1; i < walled.length; i++) {
      if ((i - 1) % coverageSteps == 9) walled[i] = 500;
    }
    expect(estimate(walled).grades[20], CoverageGrade.none);
    // Without the height at the antenna nothing can be said.
    expect(
      estimate([null, ...ring(1, 0).skip(1)]).share(CoverageGrade.unknown),
      1,
    );
  });

  test('signal strength fades with distance and hills', () {
    final near = estimate(ring(1, 0), radio: budget);
    expect(near.hasBudget, isTrue);
    expect(near.share(CoverageGrade.strong), 1);
    final far = estimate(ring(1, 0), radius: 40000, radio: budget);
    expect(far.grades.first, CoverageGrade.strong);
    expect(far.share(CoverageGrade.strong), lessThan(1));
    final hill = estimate(ring(15, 800), radio: budget);
    expect(hill.score, lessThan(near.score));
    // With a radio, a signal can still bend over a low rise.
    expect(
      estimate(ring(15, 12), radio: budget).score,
      greaterThan(estimate(ring(15, 12)).score),
    );
  });

  test('the work can be done on another thread', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final e = await container.read(coverageWorkerProvider)((
      ground: ring(15, 500),
      radius: 3000,
      antennaHeight: 10,
      earthFactor: standardEarthFactor,
      budget: null,
    ));
    expect(e.share(CoverageGrade.strong), closeTo(0.25, 1e-9));
    expect(e.farthest, 1500);
  });

  test('only spots with the same radius are ranked together', () {
    RatedSpot rated(String letter, double radius, double height) {
      final ground = ring(15, 20);
      return (
        spot: KeptSpot(
          letter: letter,
          at: const LatLng(1, 1),
          height: height,
          radius: radius,
          ground: ground,
        ),
        estimate: estimate(ground, height: height, radius: radius),
      );
    }

    final groups = rankSpots([
      rated('A', 5000, 2),
      rated('B', 10000, 10),
      rated('C', 5000, 40),
    ]);
    expect(
      [
        for (final g in groups) [for (final s in g.spots) s.spot.letter],
      ],
      [
        ['B'],
        ['C', 'A'],
      ],
    );
  });
}
