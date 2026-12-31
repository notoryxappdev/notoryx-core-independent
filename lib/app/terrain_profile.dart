/// Ground heights along a radio path, and how clear the direct line and
/// its first Fresnel zone are.
library;

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Speed of light in m/s.
const lightSpeed = 299792458.0;

/// Mean earth radius in metres.
const earthRadius = 6371000.0;

/// Radio waves bend a little with the air, so paths are worked out on an
/// earth 4/3 bigger than it is, unless the person picks something else.
const standardEarthFactor = 4 / 3;

/// Frequency to assume when the radio hasn't said which it uses.
const defaultFresnelMhz = 915.0;

/// Fraction of the first Fresnel zone that should stay clear of the ground.
const fresnelGoodRatio = 0.6;

/// Fresnel radii below this many metres are too thin to judge, so the
/// samples right at the antennas are left out.
const _minRadius = 0.5;

/// How many points along the path to ask the ground height for.
const terrainSamples = 64;

/// Radius in metres of the first Fresnel zone at a point [d1] metres from
/// one end and [d2] metres from the other, at [mhz]. Zero at the ends.
double fresnelRadius({
  required double d1,
  required double d2,
  required double mhz,
}) {
  if (d1 <= 0 || d2 <= 0 || mhz <= 0) return 0;
  final wavelength = lightSpeed / (mhz * 1e6);
  return math.sqrt(wavelength * d1 * d2 / (d1 + d2));
}

/// How far the curve of the earth lifts the ground into the path at a
/// point [d1] and [d2] metres from the ends, in metres, on an earth
/// [factor] times its real size.
double earthBulge(
  double d1,
  double d2, {
  double factor = standardEarthFactor,
}) => d1 * d2 / (2 * factor * earthRadius);

/// One point along the path, all heights in metres above sea level. The
/// ground is null where nobody has its height.
typedef ProfileSample = ({
  double distance,
  double? ground,
  double beam,
  double fresnel,
});

/// How the Fresnel zone fares at its tightest point.
enum FresnelVerdict {
  /// 60% or more of the zone is clear everywhere.
  clear,

  /// The direct line is clear but less than 60% of the zone is.
  partial,

  /// The ground reaches the direct line.
  blocked,

  /// Nothing known is in the way, but some ground heights are missing.
  unknown,
}

/// A run of points where the ground is above the direct line, and the point
/// in it where it's highest above. The numbers count along
/// [PathProfile.samples].
typedef BlockedStretch = ({int first, int last, int worst});

/// A worked-out path.
class PathProfile {
  const PathProfile({
    required this.samples,
    required this.lineOfSightClear,
    required this.worstRatio,
    this.smallestClearance,
    this.blockedStretches = const [],
    this.missing = 0,
  });

  /// Every point, from your end to the other.
  final List<ProfileSample> samples;

  /// Whether the direct line clears the ground everywhere between the ends.
  final bool lineOfSightClear;

  /// The smallest clearance divided by the Fresnel radius over the inside
  /// points; 1 is fully clear, 0 touches the direct line, below 0 cuts it.
  /// Null when the path is too short to judge.
  final double? worstRatio;

  /// The least room between the ground and the direct line, in metres, over
  /// the inside points; below 0 where the ground is in the way. The ends
  /// don't count: there it's only the height of the antenna. Null when no
  /// inside point has a height.
  final double? smallestClearance;

  /// Where the ground is in the way, from your end to the other.
  final List<BlockedStretch> blockedStretches;

  /// How many points have no ground height.
  final int missing;

  /// The worst clearance as a whole percent of the Fresnel radius.
  int get worstPercent => ((worstRatio ?? 1) * 100).round();

  FresnelVerdict get verdict {
    final ratio = worstRatio ?? 1;
    if (ratio < 0 || !lineOfSightClear) return FresnelVerdict.blocked;
    if (missing > 0) return FresnelVerdict.unknown;
    return ratio >= fresnelGoodRatio
        ? FresnelVerdict.clear
        : FresnelVerdict.partial;
  }
}

/// Works out a path [totalMetres] long from evenly spaced ground
/// [elevations] (first at your end, last at the other) with antennas
/// [startHeight] and [endHeight] metres above the ground at each end.
///
/// A null height is ground nobody has measured. Without one at either end
/// there's no line to draw, so the profile has no points.
PathProfile analyseProfile({
  required List<double?> elevations,
  required double totalMetres,
  required double startHeight,
  required double endHeight,
  required double mhz,
  double earthFactor = standardEarthFactor,
}) {
  final n = elevations.length;
  final missing = elevations.where((e) => e == null).length;
  final first = elevations.firstOrNull, last = elevations.lastOrNull;
  if (n < 2 || first == null || last == null) {
    return PathProfile(
      samples: const [],
      lineOfSightClear: true,
      worstRatio: null,
      missing: missing,
    );
  }
  final start = first + startHeight;
  final end = last + endHeight;
  final samples = <ProfileSample>[];
  final blocked = <BlockedStretch>[];
  double? worst;
  double? smallest;
  // The blocked stretch being walked through, and how deep its worst is.
  BlockedStretch? open;
  var deepest = 0.0;
  for (var i = 0; i < n; i++) {
    final d1 = totalMetres * i / (n - 1);
    final d2 = totalMetres - d1;
    final height = elevations[i];
    final ground = height == null
        ? null
        : height + earthBulge(d1, d2, factor: earthFactor);
    final beam = start + (end - start) * i / (n - 1);
    final r = fresnelRadius(d1: d1, d2: d2, mhz: mhz);
    samples.add((distance: d1, ground: ground, beam: beam, fresnel: r));
    final inside = i > 0 && i < n - 1;
    final clearance = inside && ground != null ? beam - ground : null;
    if (clearance == null || clearance >= 0) {
      if (open != null) blocked.add(open);
      open = null;
    } else if (open == null) {
      open = (first: i, last: i, worst: i);
      deepest = clearance;
    } else {
      final deeper = clearance < deepest;
      if (deeper) deepest = clearance;
      open = (first: open.first, last: i, worst: deeper ? i : open.worst);
    }
    if (clearance == null) continue;
    if (smallest == null || clearance < smallest) smallest = clearance;
    if (r < _minRadius) continue;
    final ratio = clearance / r;
    if (worst == null || ratio < worst) worst = ratio;
  }
  return PathProfile(
    samples: samples,
    lineOfSightClear: blocked.isEmpty,
    worstRatio: worst,
    smallestClearance: smallest,
    blockedStretches: blocked,
    missing: missing,
  );
}

/// [count] evenly spaced points from [a] to [b], both ends included.
List<LatLng> pathPoints(LatLng a, LatLng b, int count) => [
  for (var i = 0; i < count; i++)
    LatLng(
      a.latitude + (b.latitude - a.latitude) * i / (count - 1),
      a.longitude + (b.longitude - a.longitude) * i / (count - 1),
    ),
];
