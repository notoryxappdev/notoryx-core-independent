/// A named place as other apps share it in a chat:
///
/// ```text
/// m:<latitude>,<longitude>|<label>|<flags>
/// ```
///
/// The flag `poi` marks a place someone pointed out, `t` a position that is
/// tracked. Everything here comes from strangers, so it is measured before it
/// is used.
library;

import 'package:latlong2/latlong.dart';

import 'calls_for_help.dart' show neverHidden;
import 'mqtt_packets.dart' show tidyStranger;

/// The longest name of a shared place that is kept.
const maxSharedPlaceName = 60;

/// The longest text that is read as a place. No message is longer.
const _longest = 400;

/// A place read from a message.
typedef PlacePost = ({
  LatLng at,

  /// The name, without unseen characters. Empty when it came without one.
  String label,

  /// Whether it is a tracked position instead of a place.
  bool tracked,
});

final _where = RegExp(
  r'^m:\s*(-?\d{1,2}(?:\.\d{1,12})?)\s*,\s*(-?\d{1,3}(?:\.\d{1,12})?)\s*$',
);

/// Whether [at] is somewhere on Earth. Exactly 0,0 is what a device without
/// a position sends.
bool realPlace(LatLng at) =>
    at.latitude.isFinite &&
    at.longitude.isFinite &&
    at.latitude.abs() <= 90 &&
    at.longitude.abs() <= 180 &&
    !(at.latitude == 0 && at.longitude == 0);

/// The place that [body] is, or null when it's anything else or not a real
/// place.
PlacePost? parsePlacePost(String body) {
  if (body.length > _longest) return null;
  final parts = body.trim().split('|');
  if (parts.length < 2) return null;
  final m = _where.firstMatch(parts.first);
  if (m == null) return null;
  final at = LatLng(double.parse(m[1]!), double.parse(m[2]!));
  if (!realPlace(at)) return null;
  // One part after the position is the name; with more, the last has flags.
  final flags = parts.length > 2 ? parts.last : '';
  final label = parts.length > 2
      ? parts.sublist(1, parts.length - 1).join('/')
      : parts[1];
  return (
    at: at,
    label: tidyStranger(
      label,
      maxSharedPlaceName,
    ).replaceAll(RegExp(r'\s+'), ' ').trim(),
    // Read the way team tracking reads it.
    tracked: flags.contains('t'),
  );
}

/// The message that shares the place [at] called [name].
String placePostText(LatLng at, String name) {
  final label = tidyStranger(
    name.replaceAll('|', '/'),
    maxSharedPlaceName,
  ).replaceAll(RegExp(r'\s+'), ' ').trim();
  return 'm:${at.latitude.toStringAsFixed(6)},'
      '${at.longitude.toStringAsFixed(6)}|$label|poi';
}

/// The whole of [body], a place or tracked position, when it could hold a
/// call for help: then nobody may see only its name. Unseen characters are
/// left out. Null for anything else.
String? helpInPlace(String body) =>
    body.trimLeft().startsWith('m:') && neverHidden(body)
    ? tidyStranger(body, body.length)
    : null;

/// A shared place as plain words: its name, or its position without one.
/// One that could hold a call for help comes whole, see [helpInPlace]. Null
/// when [body] isn't a place.
String? placeWords(String body) {
  if (helpInPlace(body) case final whole?) return whole;
  final place = parsePlacePost(body);
  if (place == null) return null;
  return place.label.isNotEmpty
      ? '📍 ${place.label}'
      : '📍 ${placeDigits(place.at)}';
}

/// [at] with five decimals, as a shared position is written.
String placeDigits(LatLng at) =>
    '${at.latitude.toStringAsFixed(5)},${at.longitude.toStringAsFixed(5)}';

/// [body] with a shared place written out, for where the format would only
/// be read by people. One that could hold a call for help comes whole.
/// Anything else as it is.
String placeWrittenOut(String body) {
  if (helpInPlace(body) case final whole?) return whole;
  final place = parsePlacePost(body);
  return place == null
      ? body
      : '📍 ${placeDigits(place.at)} ${place.label}'.trim();
}
