/// Reading a way the radio planned for a limited message: what lies inside
/// its circles and what doesn't.
library;

import 'package:latlong2/latlong.dart';

import '../radio/radio.dart';
import 'range_rings.dart' show metresBetween;

/// The circle sizes offered for sending, in km.
const corridorSendKm = [5, 12, 30, 80, 200];

/// The radius code for a size in [corridorSendKm].
int corridorRadiusCode(int km) => areaRadiusKm.indexOf(km.toDouble());

/// Where a circle's middle is.
LatLng circleCentre(AreaCircle circle) =>
    LatLng(circle.latitude, circle.longitude);

/// Whether [place] is inside any of [circles].
bool insideCorridor(LatLng place, List<AreaCircle> circles) => circles.any(
  (c) =>
      c.isUnlimited ||
      metresBetween(circleCentre(c), place) <= c.radiusKm * 1000,
);
