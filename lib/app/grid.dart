/// Ways to write a position down: decimal degrees, degrees minutes and
/// seconds, UTM, MGRS and Maidenhead. All on the WGS 84 datum, which is
/// what phones and radios report.
library;

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import 'connection.dart';

/// How positions are written.
enum CoordinateFormat { decimal, dms, utm, mgrs, maidenhead }

/// Setting holding the name of the [CoordinateFormat] in use.
const coordinateFormatKey = 'coordinates.format';

/// How the person wants positions written. Decimal until they choose.
final coordinateFormatProvider = StreamProvider<CoordinateFormat>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(coordinateFormatKey)
      .map(
        (m) =>
            CoordinateFormat.values.asNameMap()[m['']] ??
            CoordinateFormat.decimal,
      ),
);

/// Changes how positions are written.
Future<void> setCoordinateFormat(MeshStore store, CoordinateFormat format) =>
    store.saveSetting(coordinateFormatKey, format.name);

/// [at] written as [format]. UTM and MGRS only cover 80° south to 84°
/// north, so nearer the poles they're written as decimal degrees.
String writePosition(LatLng at, CoordinateFormat format) => switch (format) {
  CoordinateFormat.decimal => decimalText(at),
  CoordinateFormat.dms => dmsText(at),
  CoordinateFormat.utm => utmText(at) ?? decimalText(at),
  CoordinateFormat.mgrs => mgrsText(at) ?? decimalText(at),
  CoordinateFormat.maidenhead => maidenheadText(at),
};

/// "46.12346, -8.98765": five places, about a metre.
String decimalText(LatLng at) =>
    '${at.latitude.toStringAsFixed(5)}, ${at.longitude.toStringAsFixed(5)}';

/// `43°38'33.2"N 79°23'13.7"W`, to a tenth of a second.
String dmsText(LatLng at) =>
    '${_dms(at.latitude, 'N', 'S')} ${_dms(at.longitude, 'E', 'W')}';

String _dms(double degrees, String positive, String negative) {
  // Rounded once, as tenths of a second, so 59.96" never shows as 60.0".
  final tenths = (degrees.abs() * 36000).round();
  final d = tenths ~/ 36000;
  final m = tenths % 36000 ~/ 600;
  final s = tenths % 600;
  return '$d°${'$m'.padLeft(2, '0')}\''
      '${'${s ~/ 10}'.padLeft(2, '0')}.${s % 10}"'
      '${degrees < 0 && tenths > 0 ? negative : positive}';
}

/// A UTM position. [band] is the latitude band letter, C to X.
typedef Utm = ({int zone, String band, double easting, double northing});

const _bands = 'CDEFGHJKLMNPQRSTUVWX';

// WGS 84.
const _radius = 6378137.0;
const _flattening = 1 / 298.257223563;
const _scale = 0.9996;

double _wrapped(double longitude) => (longitude + 540) % 360 - 180;

/// The UTM zone at a place, with the exceptions around Norway and
/// Svalbard.
int utmZone(double latitude, double longitude) {
  final lon = _wrapped(longitude);
  if (latitude >= 56 && latitude < 64 && lon >= 3 && lon < 12) return 32;
  if (latitude >= 72 && latitude <= 84 && lon >= 0 && lon < 42) {
    return lon < 9
        ? 31
        : lon < 21
        ? 33
        : lon < 33
        ? 35
        : 37;
  }
  return (lon + 180) ~/ 6 + 1;
}

double _atanh(double x) => 0.5 * math.log((1 + x) / (1 - x));
double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;
double _cosh(double x) => (math.exp(x) + math.exp(-x)) / 2;
double _asinh(double x) => x < 0
    ? -math.log(-x + math.sqrt(x * x + 1))
    : math.log(x + math.sqrt(x * x + 1));

/// [at] in UTM, or null outside 80° south to 84° north. The transverse
/// Mercator projection by Krüger's series, good to well under a
/// millimetre inside a zone.
Utm? toUtm(LatLng at) {
  final latitude = at.latitude;
  if (!latitude.isFinite || !at.longitude.isFinite) return null;
  if (latitude < -80 || latitude > 84) return null;
  final lon = _wrapped(at.longitude);
  final zone = utmZone(latitude, lon);
  final band = _bands[math.min((latitude + 80) ~/ 8, _bands.length - 1)];

  final phi = latitude * math.pi / 180;
  final lambda = (lon - (zone * 6 - 183)) * math.pi / 180;
  const n = _flattening / (2 - _flattening);
  const n2 = n * n, n3 = n2 * n, n4 = n3 * n;
  const rectifying = _radius / (1 + n) * (1 + n2 / 4 + n4 / 64);
  const alpha = [
    n / 2 - 2 / 3 * n2 + 5 / 16 * n3 + 41 / 180 * n4,
    13 / 48 * n2 - 3 / 5 * n3 + 557 / 1440 * n4,
    61 / 240 * n3 - 103 / 140 * n4,
    49561 / 161280 * n4,
  ];
  final e = math.sqrt(_flattening * (2 - _flattening));
  final sinPhi = math.sin(phi);
  final t = _sinh(_atanh(sinPhi) - e * _atanh(e * sinPhi));
  final xi = math.atan2(t, math.cos(lambda));
  final eta = _asinh(
    math.sin(lambda) / math.sqrt(t * t + math.pow(math.cos(lambda), 2)),
  );
  var x = eta, y = xi;
  for (var j = 1; j <= alpha.length; j++) {
    x += alpha[j - 1] * math.cos(2 * j * xi) * _sinh(2 * j * eta);
    y += alpha[j - 1] * math.sin(2 * j * xi) * _cosh(2 * j * eta);
  }
  return (
    zone: zone,
    band: band,
    easting: 500000 + _scale * rectifying * x,
    northing: _scale * rectifying * y + (latitude < 0 ? 10000000 : 0),
  );
}

/// "17T 630084 4833439", to the nearest metre, or null near the poles.
String? utmText(LatLng at) {
  final utm = toUtm(at);
  if (utm == null) return null;
  return '${utm.zone}${utm.band} ${utm.easting.round()} '
      '${utm.northing.round()}';
}

const _columns = ['ABCDEFGH', 'JKLMNPQR', 'STUVWXYZ'];
const _rows = 'ABCDEFGHJKLMNPQRSTUV';

/// "31U DQ 48251 11932": the one metre square [at] is in, or null near the
/// poles. MGRS names squares, so the numbers are cut, not rounded.
String? mgrsText(LatLng at) {
  final utm = toUtm(at);
  if (utm == null) return null;
  // A hair more, so a whole number that came out as 499999.9999999 isn't
  // cut to the square before it.
  final east = (utm.easting + 1e-5).floor();
  final north = (utm.northing + 1e-5).floor();
  final column = _columns[(utm.zone - 1) % 3][east ~/ 100000 - 1];
  final row = _rows[(north ~/ 100000 + (utm.zone.isEven ? 5 : 0)) % 20];
  String five(int metres) => '${metres % 100000}'.padLeft(5, '0');
  return '${utm.zone}${utm.band} $column$row ${five(east)} ${five(north)}';
}

/// "FN31pr": the six character Maidenhead square [at] is in.
String maidenheadText(LatLng at) {
  // The poles and the date line belong to the last square before them.
  final lon = math.min(_wrapped(at.longitude) + 180, 360 - 1e-9);
  final lat = (at.latitude + 90).clamp(0.0, 180 - 1e-9);
  final east = (lon * 12 + 1e-9).floor();
  final north = (lat * 24 + 1e-9).floor();
  String letter(int from, int index) => String.fromCharCode(from + index);
  return '${letter(0x41, east ~/ 240)}${letter(0x41, north ~/ 240)}'
      '${east ~/ 24 % 10}${north ~/ 24 % 10}'
      '${letter(0x61, east % 24)}${letter(0x61, north % 24)}';
}
