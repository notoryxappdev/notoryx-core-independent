// Finding the shortest walk along trails.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/range_rings.dart' show metresBetween, pointAt;
import 'package:notoryx_core/app/trail_router.dart';

import '../support/trail_reply.dart';

const home = LatLng(46.5, 8.25);

/// The spot [east] and [north] metres from [home].
LatLng spot(double east, double north) =>
    pointAt(pointAt(home, north, 0), east, 90);

(double, double) at(double east, double north) {
  final p = spot(east, north);
  return (p.latitude, p.longitude);
}

TrailRoute found(TrailRouteResult result) {
  expect(
    result,
    isA<TrailRoute>(),
    reason: result is NoTrailRoute ? result.problem.name : null,
  );
  return result as TrailRoute;
}

TrailRouteProblem problem(TrailRouteResult result) =>
    (result as NoTrailRoute).problem;

void main() {
  test('ends meet the trail between its points, not only at them', () {
    final net = TrailNetwork([
      trailLines([
        [at(0, 0), at(4000, 0)],
      ]),
    ]);
    final route = found(net.route(spot(1000, 100), spot(3000, -50)));
    expect(route.trailMetres, closeTo(2000, 2));
    expect(route.startOffMetres, closeTo(100, 1));
    expect(route.endOffMetres, closeTo(50, 1));
    expect(route.metres, closeTo(2150, 3));
    expect(route.points, hasLength(2));
    expect(metresBetween(route.points.first, spot(1000, 0)), lessThan(1));
    expect(metresBetween(route.points.last, spot(3000, 0)), lessThan(1));
  });

  test('the shorter of two ways round is taken', () {
    final net = TrailNetwork([
      trailLines([
        [at(0, 0), at(0, 1000), at(1000, 1000), at(1000, 0)],
        [at(0, 0), at(500, -200), at(1000, 0)],
      ]),
    ]);
    final route = found(net.route(spot(0, 0), spot(1000, 0)));
    expect(route.trailMetres, closeTo(2 * math.sqrt(290000), 3));
    expect(route.points, hasLength(3));
  });

  test('trails of different areas join where they share a point', () {
    final one = trailLines([
      [at(0, 0), at(1000, 0)],
    ]);
    final two = trailLines([
      [at(1000, 0), at(2000, 0)],
      // The part both areas have.
      [at(0, 0), at(1000, 0)],
    ]);
    final apart = TrailNetwork([one]).route(spot(100, 0), spot(1900, 0));
    expect(problem(apart), TrailRouteProblem.endTooFar);
    final joined = TrailNetwork([one, two]).route(spot(100, 0), spot(1900, 0));
    expect(found(joined).trailMetres, closeTo(1800, 2));
  });

  test('it says which end is too far from a trail', () {
    final net = TrailNetwork([
      trailLines([
        [at(0, 0), at(1000, 0)],
      ]),
    ]);
    expect(
      problem(net.route(spot(0, 520), spot(900, 0))),
      TrailRouteProblem.startTooFar,
    );
    expect(
      problem(net.route(spot(0, 480), spot(900, -520))),
      TrailRouteProblem.endTooFar,
    );
    expect(net.route(spot(0, 480), spot(900, -480)), isA<TrailRoute>());
  });

  test('trails that never meet give no route', () {
    final net = TrailNetwork([
      trailLines([
        [at(0, 0), at(1000, 0)],
        [at(0, 2000), at(1000, 2000)],
      ]),
    ]);
    expect(
      problem(net.route(spot(0, 0), spot(0, 2000))),
      TrailRouteProblem.notConnected,
    );
  });

  test('a stray path next to the start does not spoil the route', () {
    final net = TrailNetwork([
      trailLines([
        [at(0, 20), at(50, 20)],
        [at(-100, -60), at(3000, -60)],
      ]),
    ]);
    final route = found(net.route(spot(0, 0), spot(2000, -60)));
    expect(route.startOffMetres, closeTo(60, 1));
    expect(route.trailMetres, closeTo(2000, 3));
  });

  test('the same place twice is no route', () {
    final net = TrailNetwork([
      trailLines([
        [at(0, 0), at(1000, 0)],
      ]),
    ]);
    expect(
      problem(net.route(spot(500, 10), spot(500, 10))),
      TrailRouteProblem.samePlace,
    );
  });

  test('no trails at all', () {
    expect(
      problem(TrailNetwork([trailLines([])]).route(home, home)),
      TrailRouteProblem.startTooFar,
    );
  });

  test('it finds the same length as trying everything', () {
    final random = math.Random(42);
    for (var round = 0; round < 25; round++) {
      const n = 25;
      final spots = [
        for (var i = 0; i < n; i++)
          at(random.nextDouble() * 5000, random.nextDouble() * 5000),
      ];
      final lengths = [
        for (var i = 0; i < n; i++)
          [for (var j = 0; j < n; j++) i == j ? 0.0 : double.infinity],
      ];
      final lines = <List<(double, double)>>[];
      LatLng place(int i) => LatLng(spots[i].$1, spots[i].$2);
      void join(int i, int j) {
        if (i == j) return;
        lines.add([spots[i], spots[j]]);
        lengths[i][j] = lengths[j][i] = metresBetween(place(i), place(j));
      }

      for (var i = 1; i < n; i++) {
        join(i, random.nextInt(i));
      }
      for (var i = 0; i < 20; i++) {
        join(random.nextInt(n), random.nextInt(n));
      }
      for (var k = 0; k < n; k++) {
        for (var i = 0; i < n; i++) {
          for (var j = 0; j < n; j++) {
            lengths[i][j] = math.min(
              lengths[i][j],
              lengths[i][k] + lengths[k][j],
            );
          }
        }
      }
      final net = TrailNetwork([trailLines(lines)]);
      final route = found(net.route(place(0), place(n - 1)));
      expect(route.trailMetres, closeTo(lengths[0][n - 1], 0.5));
    }
  });

  test('a large network is searched', () {
    // 200 by 200 crossings.
    final net = TrailNetwork([
      trailLines([
        for (var i = 0; i < 200; i++) ...[
          [for (var j = 0; j < 200; j++) (46 + i * 0.001, 8 + j * 0.001)],
          [for (var j = 0; j < 200; j++) (46 + j * 0.001, 8 + i * 0.001)],
        ],
      ]),
    ]);
    final route = found(
      net.route(const LatLng(46, 8), const LatLng(46.199, 8.199)),
    );
    expect(route.points, hasLength(greaterThan(390)));
    expect(simplifyLine(route.points, 200), hasLength(lessThanOrEqualTo(200)));
  });

  test('walking time is rough: whole five minutes at an easy pace', () {
    TrailRoute walk(double metres) => TrailRoute(
      points: const [],
      trailMetres: metres,
      startOffMetres: 0,
      endOffMetres: 0,
    );
    expect(walk(8000).walkingTime, const Duration(hours: 2));
    expect(walk(1100).walkingTime, const Duration(minutes: 15));
    expect(walk(20).walkingTime, const Duration(minutes: 5));
  });

  test('a long line is thinned without losing its corner', () {
    final line = [
      for (var i = 0; i <= 500; i++) spot(i * 10.0, 0),
      for (var i = 1; i <= 500; i++) spot(5000, i * 10.0),
    ];
    final thin = simplifyLine(line, 3);
    expect(thin, [line.first, line[500], line.last]);
    expect(simplifyLine(line, 2000), same(line));
  });
}
