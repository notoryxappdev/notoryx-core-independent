/// Where an antenna can be heard, judged from the shape of the ground: how
/// the hills, the curve of the earth and the distance wear the signal down
/// in every direction. An estimate, blind to trees and buildings.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart' show LatLng;

import 'range_rings.dart' show pointAt;
import 'terrain_profile.dart';

/// How many directions are checked, evenly around the compass.
const coverageDirections = 36;

/// How many points are checked in each direction.
const coverageSteps = 30;

/// How high the other radio is taken to be held, in metres.
const coverageReceiverHeight = 1.5;

/// Gain of the two antennas together, in dB.
const coverageAntennaGain = 4.0;

/// Noise a receiver adds of its own, in dB.
const _receiverNoise = 6.0;

/// Signal to spare, in dB, from which a place counts as good.
const coverageGoodMargin = 10.0;

/// Loss from free space alone over [km] at [mhz], in dB.
double freeSpaceLoss({required double km, required double mhz}) =>
    km <= 0 || mhz <= 0 ? 0 : 20 * _log10(km) + 20 * _log10(mhz) + 32.44;

/// How far an edge reaches into the path, as the number diffraction is
/// worked out from: [h] metres above the line between the ends (below 0
/// when under it), [d1] and [d2] metres from them.
double diffractionNumber({
  required double h,
  required double d1,
  required double d2,
  required double mhz,
}) {
  final wavelength = lightSpeed / (mhz * 1e6);
  return h * math.sqrt(2 * (d1 + d2) / (wavelength * d1 * d2));
}

/// Loss in dB over one sharp edge with diffraction number [v].
double edgeLoss(double v) {
  if (v <= -0.78) return 0;
  final x = v - 0.1;
  return 6.9 + 20 * _log10(math.sqrt(x * x + 1) + x);
}

/// The weakest signal, in dBm, a radio can still read at these settings.
double sensitivityDbm({
  required double bandwidthKhz,
  required int spreadingFactor,
}) =>
    -174 +
    10 * _log10(bandwidthKhz * 1000) +
    _receiverNoise -
    2.5 * (spreadingFactor - 4);

double _log10(double x) => math.log(x) / math.ln10;

/// Loss in dB from the ground between two antennas [heights].first and
/// [heights].last, which are the antenna tops; the rest is the ground, all
/// [step] metres apart on a flat line. The worst edge counts, then the
/// worst on each side of it, so three at most.
double terrainLoss(List<double> heights, double step, double mhz) {
  final main = _worstEdge(heights, 0, heights.length - 1, step, mhz);
  if (main == null || main.v <= -0.78) return 0;
  final before = _worstEdge(heights, 0, main.at, step, mhz);
  final after = _worstEdge(heights, main.at, heights.length - 1, step, mhz);
  return edgeLoss(main.v) +
      (before == null ? 0 : edgeLoss(before.v)) +
      (after == null ? 0 : edgeLoss(after.v));
}

({int at, double v})? _worstEdge(
  List<double> heights,
  int from,
  int to,
  double step,
  double mhz,
) {
  ({int at, double v})? worst;
  for (var i = from + 1; i < to; i++) {
    final line =
        heights[from] +
        (heights[to] - heights[from]) * (i - from) / (to - from);
    final v = diffractionNumber(
      h: heights[i] - line,
      d1: (i - from) * step,
      d2: (to - i) * step,
      mhz: mhz,
    );
    if (worst == null || v > worst.v) worst = (at: i, v: v);
  }
  return worst;
}

/// What the radio puts out and can hear, for working out signal strength.
typedef RadioBudget = ({
  double mhz,
  double bandwidthKhz,
  int spreadingFactor,
  int txPowerDbm,
});

/// How one place does.
enum CoverageGrade {
  /// A good signal, or in plain view when the radio's settings aren't known.
  strong,

  /// Just enough signal, with little to spare.
  weak,

  /// Too little signal, or hidden behind the ground.
  none,

  /// Can't be said, as ground heights are missing.
  unknown,
}

/// The points to get ground heights for: [origin], then every step of each
/// direction out to [radius] metres, starting north and going clockwise.
List<LatLng> coveragePoints(LatLng origin, double radius) => [
  origin,
  for (var d = 0; d < coverageDirections; d++)
    for (var s = 1; s <= coverageSteps; s++)
      pointAt(origin, radius * s / coverageSteps, d * 360 / coverageDirections),
];

/// What a coverage estimate is worked out from.
typedef CoverageQuestion = ({
  /// Heights in the order of [coveragePoints], null where unknown.
  List<double?> ground,
  double radius,
  double antennaHeight,
  double earthFactor,

  /// Null when the radio's settings aren't known; then only plain view is
  /// judged.
  RadioBudget? budget,
});

/// A worked-out estimate.
final class CoverageEstimate {
  CoverageEstimate({
    required this.grades,
    required this.radius,
    required this.hasBudget,
  });

  /// One for each of [coveragePoints] but the first.
  final List<CoverageGrade> grades;

  /// Metres out to the last points.
  final double radius;

  /// Whether signal strength was worked out, or only plain view.
  final bool hasBudget;

  late final _shares = _areaShares();

  Map<CoverageGrade, double> _areaShares() {
    final parts = {for (final g in CoverageGrade.values) g: 0};
    for (var i = 0; i < grades.length; i++) {
      // A point stands for the slice of ring that ends at it. The ring from
      // step s-1 to step s has an area of 2s-1 parts.
      parts[grades[i]] = parts[grades[i]]! + 2 * (i % coverageSteps) + 1;
    }
    const all = coverageDirections * coverageSteps * coverageSteps;
    return parts.map((grade, n) => MapEntry(grade, n / all));
  }

  /// The share of the circle's area that is [grade], from 0 to 1.
  double share(CoverageGrade grade) => _shares[grade]!;

  /// Metres to the farthest place with a signal; 0 when there's none.
  late final double farthest = () {
    var step = 0;
    for (var i = 0; i < grades.length; i++) {
      if (grades[i] == CoverageGrade.strong ||
          grades[i] == CoverageGrade.weak) {
        step = math.max(step, i % coverageSteps + 1);
      }
    }
    return radius * step / coverageSteps;
  }();

  /// What spots are ranked by: good ground, and half of the weak.
  double get score =>
      share(CoverageGrade.strong) + share(CoverageGrade.weak) / 2;
}

/// Works out [question]. Quick, but not quick enough for a drawn frame on
/// a slow phone, so screens run it through `coverageWorkerProvider`.
CoverageEstimate estimateCoverage(CoverageQuestion question) {
  final (:ground, :radius, :antennaHeight, :earthFactor, :budget) = question;
  assert(ground.length == coverageDirections * coverageSteps + 1);
  final origin = ground.first;
  if (origin == null) {
    return CoverageEstimate(
      grades: List.filled(
        coverageDirections * coverageSteps,
        CoverageGrade.unknown,
      ),
      radius: radius,
      hasBudget: budget != null,
    );
  }
  final step = radius / coverageSteps;
  final top = origin + antennaHeight;
  final drops = [
    for (var s = 0; s <= coverageSteps; s++)
      math.pow(s * step, 2) / (2 * earthFactor * earthRadius),
  ];
  final grades = <CoverageGrade>[];
  for (var d = 0; d < coverageDirections; d++) {
    // Heights along this direction as seen on a flat line: the antenna,
    // then the ground sinking away with the curve of the earth.
    final line = <double>[top];
    var gap = false;
    var steepest = double.negativeInfinity;
    for (var s = 1; s <= coverageSteps; s++) {
      final height = ground[1 + d * coverageSteps + s - 1];
      if (height == null) {
        gap = true;
        // Holds the place, far below anything, so it can't be an edge.
        line.add(-1e6);
        grades.add(CoverageGrade.unknown);
        continue;
      }
      final flat = height - drops[s];
      final receiver = flat + coverageReceiverHeight;
      final CoverageGrade known;
      if (budget == null) {
        known = (receiver - top) / (s * step) >= steepest
            ? CoverageGrade.strong
            : CoverageGrade.none;
      } else {
        final signal =
            budget.txPowerDbm +
            coverageAntennaGain -
            freeSpaceLoss(km: s * step / 1000, mhz: budget.mhz) -
            terrainLoss([...line, receiver], step, budget.mhz);
        final spare =
            signal -
            sensitivityDbm(
              bandwidthKhz: budget.bandwidthKhz,
              spreadingFactor: budget.spreadingFactor,
            );
        known = spare >= coverageGoodMargin
            ? CoverageGrade.strong
            : spare >= 0
            ? CoverageGrade.weak
            : CoverageGrade.none;
      }
      // Unknown ground on the way could still be in the way. Only what's
      // out of reach without it is certain.
      grades.add(
        gap && known != CoverageGrade.none ? CoverageGrade.unknown : known,
      );
      steepest = math.max(steepest, (flat - top) / (s * step));
      line.add(flat);
    }
  }
  return CoverageEstimate(
    grades: grades,
    radius: radius,
    hasBudget: budget != null,
  );
}
