/// Channel keys typed by hand.
library;

import 'dart:typed_data';

import '../radio/radio.dart' show fromHex;

final _spaces = RegExp(r'[\s:-]+');
final _key = RegExp(r'^[0-9a-fA-F]{32}$');

/// The channel key in [text], 32 hex digits with or without spaces or colons
/// between them, or null when it isn't one. All zeros marks an empty place
/// in the radio, so that is none either.
Uint8List? parseChannelKey(String text) {
  final digits = text.replaceAll(_spaces, '');
  if (!_key.hasMatch(digits)) return null;
  final key = Uint8List.fromList(fromHex(digits.toLowerCase()));
  return key.every((b) => b == 0) ? null : key;
}
