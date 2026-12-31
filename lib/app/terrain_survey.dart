/// Runs a coverage estimate: which spot, fetching the ground around it, and
/// working it out again whenever a height or the radio's settings change.
library;

import 'dart:isolate';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../presets/area_presets_provider.dart' show radioPositionProvider;
import 'connection.dart';
import 'cover_mode.dart';
import 'elevation.dart';
import 'terrain_coverage.dart';
import 'terrain_store.dart';

/// Works out an estimate away from the screen's own thread. Tests replace
/// this to do it on the spot.
final coverageWorkerProvider =
    Provider<Future<CoverageEstimate> Function(CoverageQuestion)>(
      (ref) => _workAway,
    );

// On its own so that nothing but the question travels to the other thread.
Future<CoverageEstimate> _workAway(CoverageQuestion question) => kIsWeb
    ? Future.value(estimateCoverage(question))
    : Isolate.run(() => estimateCoverage(question));

/// What the connected radio puts out and can hear, or null without one.
final radioBudgetProvider = Provider<RadioBudget?>((ref) {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) return null;
  final self = state.radio.self;
  if (self.frequencyMhz <= 0 ||
      self.bandwidthKhz <= 0 ||
      self.spreadingFactor < 5 ||
      self.spreadingFactor > 12) {
    return null;
  }
  return (
    mhz: self.frequencyMhz,
    bandwidthKhz: self.bandwidthKhz,
    spreadingFactor: self.spreadingFactor,
    txPowerDbm: self.txPowerDbm,
  );
});

/// The ground that was fetched around a spot.
typedef SurveyedGround = ({LatLng origin, double radius, List<double?> ground});

final class TerrainSurvey {
  const TerrainSurvey({this.picked, this.ground, this.progress, this.problem});

  /// The spot picked on the map; null to use the radio's own position.
  final LatLng? picked;
  final SurveyedGround? ground;

  /// The share fetched so far, or null when nothing is being fetched.
  final double? progress;

  /// Why the last try didn't work.
  final ElevationProblem? problem;

  bool get busy => progress != null;
}

final terrainSurveyProvider =
    NotifierProvider<TerrainSurveyController, TerrainSurvey>(
      TerrainSurveyController.new,
    );

class TerrainSurveyController extends Notifier<TerrainSurvey> {
  ElevationCancel? _stop;

  @override
  TerrainSurvey build() {
    // Starts over when the cover goes up or comes down.
    ref.watch(coverModeProvider);
    ref.onDispose(_halt);
    return const TerrainSurvey();
  }

  void _halt() {
    _stop?.cancel();
    _stop = null;
  }

  /// Puts the antenna at [at], or back at the radio with null.
  void pick(LatLng? at) {
    _halt();
    state = TerrainSurvey(picked: at);
  }

  /// Looks [radius] metres out from now on.
  void setRadius(double radius) {
    final choices = ref.read(terrainChoicesProvider);
    if (choices.coverageRadius == radius) return;
    _halt();
    ref
        .read(terrainChoicesProvider.notifier)
        .use(choices.copyWith(coverageRadius: radius));
    state = TerrainSurvey(picked: state.picked);
  }

  /// Shows a kept spot again, from the ground kept with it.
  void show(KeptSpot spot) {
    _halt();
    ref
        .read(terrainChoicesProvider.notifier)
        .use(
          ref
              .read(terrainChoicesProvider)
              .copyWith(
                coverageHeight: spot.height,
                coverageRadius: spot.radius,
              ),
        );
    state = TerrainSurvey(
      picked: spot.at,
      ground: (origin: spot.at, radius: spot.radius, ground: spot.ground),
    );
  }

  /// Stops fetching.
  void cancel() {
    _halt();
    state = TerrainSurvey(picked: state.picked, ground: state.ground);
  }

  /// Fetches the ground around the spot. Does nothing without a spot.
  Future<void> estimate() async {
    final picked = state.picked;
    final radio = ref.read(radioPositionProvider);
    final origin =
        picked ?? (radio == null ? null : LatLng(radio.lat, radio.lon));
    if (origin == null) return;
    final radius = ref.read(terrainChoicesProvider).coverageRadius;
    _halt();
    final stop = _stop = ElevationCancel();
    // Whatever happens meanwhile (another spot, the screen's owner gone),
    // only the newest look-up may change what's shown.
    bool current() => ref.mounted && identical(_stop, stop);
    state = TerrainSurvey(picked: picked, progress: 0);
    try {
      final ground = await ref
          .read(elevationClientProvider)
          .heights(
            coveragePoints(origin, radius),
            stop: stop,
            onProgress: (done) {
              if (current()) {
                state = TerrainSurvey(picked: picked, progress: done);
              }
            },
          );
      if (!current()) return;
      state = TerrainSurvey(
        picked: picked,
        ground: (origin: origin, radius: radius, ground: ground),
      );
    } on Object catch (e) {
      if (!current()) return;
      state = TerrainSurvey(
        picked: picked,
        problem: e is ElevationProblem ? e : ElevationProblem.badReply,
      );
    }
  }
}

/// An estimate and the ground it was made from.
typedef DrawnEstimate = ({SurveyedGround on, CoverageEstimate estimate});

/// The estimate for the ground fetched last, worked out again at once when
/// a height, the air or the radio's settings change.
final coverageEstimateProvider = FutureProvider<DrawnEstimate?>((ref) async {
  final on = ref.watch(terrainSurveyProvider.select((s) => s.ground));
  final work = ref.watch(coverageWorkerProvider);
  final (height, air) = ref.watch(
    terrainChoicesProvider.select((c) => (c.coverageHeight, c.air)),
  );
  final budget = ref.watch(radioBudgetProvider);
  if (on == null) return null;
  final estimate = await work((
    ground: on.ground,
    radius: on.radius,
    antennaHeight: height,
    earthFactor: air.factor,
    budget: budget,
  ));
  return (on: on, estimate: estimate);
});

/// A kept spot and how it does with the radio as it's set now.
typedef RatedSpot = ({KeptSpot spot, CoverageEstimate estimate});

/// The kept spots, all worked out with the same radio settings and air, so
/// that comparing them is fair.
final ratedSpotsProvider = FutureProvider<List<RatedSpot>>((ref) async {
  final spots = ref.watch(keptSpotsProvider).value ?? const [];
  final work = ref.watch(coverageWorkerProvider);
  final air = ref.watch(terrainChoicesProvider.select((c) => c.air));
  final budget = ref.watch(radioBudgetProvider);
  return [
    for (final spot in spots)
      (
        spot: spot,
        estimate: await work((
          ground: spot.ground,
          radius: spot.radius,
          antennaHeight: spot.height,
          earthFactor: air.factor,
          budget: budget,
        )),
      ),
  ];
});

/// [spots] in groups of the same radius, the widest first, and the best
/// first in each. Spots with different radii aren't compared: a share of a
/// small circle says nothing about a share of a big one.
List<({double radius, List<RatedSpot> spots})> rankSpots(
  List<RatedSpot> spots,
) {
  final radii = {for (final s in spots) s.spot.radius}.toList()
    ..sort((a, b) => b.compareTo(a));
  return [
    for (final radius in radii)
      (
        radius: radius,
        spots:
            [
              for (final s in spots)
                if (s.spot.radius == radius) s,
            ]..sort((a, b) {
              final score = b.estimate.score.compareTo(a.estimate.score);
              return score != 0
                  ? score
                  : b.estimate.farthest.compareTo(a.estimate.farthest);
            }),
      ),
  ];
}
