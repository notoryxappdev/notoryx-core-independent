/// Distances in words, in the units the person wants.
library;

import 'range_rings.dart';
import 'units.dart';

export 'units.dart' show distanceUnitProvider;

/// "850 m", "12.4 km", "160 ft", "7.7 mi". Like [ringLabel], with feet for
/// anything shorter than [feetBelow] metres, which is a tenth of a mile
/// unless told otherwise.
String shownDistance(
  double metres,
  DistanceUnit unit, {
  double feetBelow = metresPerMile / 10,
}) {
  if (unit == DistanceUnit.imperial && metres < feetBelow) {
    return '${(metres / metresPerFoot / 10).round() * 10} ft';
  }
  return ringLabel(metres, unit);
}

/// A limit or radius the person picks, like "200 m" or "660 ft". Feet go
/// further up than in [shownDistance], so that neighbouring choices don't
/// read the same.
String shownLimit(double metres, DistanceUnit unit) =>
    shownDistance(metres, unit, feetBelow: metresPerMile / 2);

/// How long a track or route is: "640 m", "12.43 km", "7.72 mi".
String shownLength(double metres, DistanceUnit unit) {
  if (unit == DistanceUnit.imperial) {
    return metres < metresPerMile / 10
        ? shownDistance(metres, unit)
        : '${(metres / metresPerMile).toStringAsFixed(2)} mi';
  }
  return metres < 1000
      ? '${metres.round()} m'
      : '${(metres / 1000).toStringAsFixed(2)} km';
}

/// How exact a position is: "12 m", "39 ft".
String shownAccuracy(double metres, DistanceUnit unit) =>
    '${heightIn(metres, unit).round()} ${heightUnitName(unit)}';

/// Square kilometres in a square mile.
const _squareKmPerSquareMile = 2.589988;

/// "340 km²", "130 mi²". One decimal place under ten.
String shownArea(double squareKm, DistanceUnit unit) {
  final imperial = unit == DistanceUnit.imperial;
  final value = imperial ? squareKm / _squareKmPerSquareMile : squareKm;
  return '${value.toStringAsFixed(value < 10 ? 1 : 0)} '
      '${imperial ? 'mi²' : 'km²'}';
}
