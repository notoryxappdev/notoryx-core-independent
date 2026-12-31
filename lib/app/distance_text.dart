/// Distances in the units used where the phone is set to.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'range_rings.dart';

/// Metres in a foot.
const _metresPerFoot = 0.3048;

/// Miles or kilometres, from the phone's region. Tests replace this.
final distanceUnitProvider = Provider<DistanceUnit>(
  (ref) => distanceUnitFor(WidgetsBinding.instance.platformDispatcher.locale),
);

/// "850 m", "12.4 km", "160 ft", "7.7 mi". Like [ringLabel], with feet for
/// anything shorter than a tenth of a mile.
String shownDistance(double metres, DistanceUnit unit) {
  if (unit == DistanceUnit.imperial && metres < metresPerMile / 10) {
    return '${(metres / _metresPerFoot / 10).round() * 10} ft';
  }
  return ringLabel(metres, unit);
}

/// Square kilometres in a square mile.
const _squareKmPerSquareMile = 2.589988;

/// "340 km²", "130 mi²". One decimal place under ten.
String shownArea(double squareKm, DistanceUnit unit) {
  final imperial = unit == DistanceUnit.imperial;
  final value = imperial ? squareKm / _squareKmPerSquareMile : squareKm;
  return '${value.toStringAsFixed(value < 10 ? 1 : 0)} '
      '${imperial ? 'mi²' : 'km²'}';
}
