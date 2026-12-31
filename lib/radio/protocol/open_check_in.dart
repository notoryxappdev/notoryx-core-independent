/// Safety check-ins sent by other apps as a channel datagram, and the plain
/// channel text that can travel with one. This app only reads them: it
/// never sends this format.
library;

import 'dart:convert';
import 'dart:typed_data';

/// The channel data type the check-ins use (a development number).
const openCheckInDataType = 0xFF46;

/// How often a call for help from another app may alert in a channel whose
/// alerts are off.
const openCheckInQuietAlertEvery = Duration(minutes: 5);

/// The longest name a check-in may carry, in bytes.
const openCheckInNameBytes = 24;

/// The longest note a check-in may carry, in bytes.
const openCheckInNoteBytes = 80;

/// What a check-in says about its sender.
enum OpenCheckInStatus {
  safe(1, 'Safe'),
  needsHelp(2, 'Needs help'),
  onTheWay(3, 'On the way'),
  atMeetingPoint(4, 'At the meeting point');

  const OpenCheckInStatus(this.code, this.words);

  /// The number on the air.
  final int code;

  /// The English words stored in the chat, where every app can read them.
  final String words;

  /// The status with this [code], or null for one this app doesn't know.
  static OpenCheckInStatus? fromCode(int code) {
    for (final s in values) {
      if (s.code == code) return s;
    }
    return null;
  }
}

/// One check-in as it came off the air. Nothing in it is proven: the name
/// and the key are only what the sender claims.
final class OpenCheckIn {
  const OpenCheckIn({
    required this.kind,
    required this.status,
    required this.id,
    required this.sentAt,
    required this.senderPrefix,
    required this.name,
    required this.note,
    this.latitude,
    this.longitude,
  });

  /// The sender's own kind number. Kept as it came.
  final int kind;
  final OpenCheckInStatus status;

  /// Ties the datagram to its text twin. Never 0.
  final int id;

  /// When the sender says it was sent, Unix seconds.
  final int sentAt;

  /// The first 6 bytes of the sender's public key, as lower case hex.
  final String senderPrefix;

  /// The claimed name, cleaned up. Empty when none was given.
  final String name;
  final String note;
  final double? latitude;
  final double? longitude;

  /// [id] as it is written in the text: 4 hex digits.
  String get tag => openCheckInTag(id);

  /// Who to show as the sender: the claimed name, else the key prefix.
  String get sender => name.isEmpty ? senderPrefix.toUpperCase() : name;

  /// The check-in as a channel text every app can read.
  String get text => [
    'CHECK-IN: ${status.words}.',
    if (note.isNotEmpty) note,
    if (latitude != null && longitude != null)
      _coordinates(latitude!, longitude!),
    '[fs:$tag]',
  ].join(' ');

  /// Reads a datagram's [payload]. Null for anything cut short, malformed
  /// or of a kind this app doesn't know.
  static OpenCheckIn? parse(List<int> payload) {
    const fixed = 16;
    if (payload.length < fixed + 1) return null;
    final bytes = Uint8List.fromList(payload);
    final data = ByteData.sublistView(bytes);
    if (bytes[0] != 1) return null;
    final status = OpenCheckInStatus.fromCode(bytes[2]);
    if (status == null) return null;
    final flags = bytes[3];
    // Other flags could mean fields this app can't place.
    if (flags & ~1 != 0) return null;
    final id = data.getUint16(4, Endian.little);
    if (id == 0) return null;
    final sentAt = data.getUint32(6, Endian.little);
    final prefix = bytes.sublist(10, fixed);
    var at = fixed;
    double? latitude;
    double? longitude;
    if (flags & 1 != 0) {
      if (bytes.length < at + 8 + 1) return null;
      latitude = data.getInt32(at, Endian.little) / 1e6;
      longitude = data.getInt32(at + 4, Endian.little) / 1e6;
      if (latitude.abs() > 90 || longitude.abs() > 180) return null;
      at += 8;
    }
    final nameLength = bytes[at++];
    if (nameLength > openCheckInNameBytes) return null;
    if (bytes.length < at + nameLength) return null;
    final noteLength = bytes.length - at - nameLength;
    if (noteLength > openCheckInNoteBytes) return null;
    final String name;
    final String note;
    try {
      name = utf8.decode(bytes.sublist(at, at + nameLength));
      note = utf8.decode(bytes.sublist(at + nameLength));
    } on FormatException {
      return null;
    }
    return OpenCheckIn(
      kind: bytes[1],
      status: status,
      id: id,
      sentAt: sentAt,
      senderPrefix: [
        for (final b in prefix) b.toRadixString(16).padLeft(2, '0'),
      ].join(),
      // A colon would be read as the end of the name in a channel text.
      name: _clean(name.replaceAll(':', ' ')),
      note: _clean(note),
      latitude: latitude,
      longitude: longitude,
    );
  }
}

/// [id] as 4 hex digits.
String openCheckInTag(int id) =>
    (id & 0xFFFF).toRadixString(16).toUpperCase().padLeft(4, '0');

final _twin = RegExp(
  r'^CHECK-IN:(.*)\[fs:([0-9A-Fa-f]{4})\]\s*$',
  dotAll: true,
);

/// The check-in id in a channel text [body] that begins `CHECK-IN:` and
/// ends `[fs:XXXX]`. Null for any other text.
int? openCheckInTextId(String body) {
  final m = _twin.firstMatch(body);
  if (m == null) return null;
  final id = int.parse(m.group(2)!, radix: 16);
  return id == 0 ? null : id;
}

final _needsHelp = RegExp(r'^needs? help(?![a-z0-9])');

/// What a check-in text [body] says about its sender, when it uses words
/// this app knows. Null for other texts and other words.
OpenCheckInStatus? openCheckInTextStatus(String body) {
  final m = _twin.firstMatch(body);
  if (m == null || openCheckInTextId(body) == null) return null;
  final words = m.group(1)!.trim().toLowerCase();
  // Only the exact words: "needless" or "needs a lift" is no call for help.
  if (_needsHelp.hasMatch(words)) return OpenCheckInStatus.needsHelp;
  if (words.startsWith('safe')) return OpenCheckInStatus.safe;
  if (words.startsWith('on the way')) return OpenCheckInStatus.onTheWay;
  if (words.startsWith('at the meeting point') ||
      words.startsWith('at meeting point')) {
    return OpenCheckInStatus.atMeetingPoint;
  }
  return null;
}

/// Whether [body] is a check-in from another app that says its sender
/// needs help.
bool openCheckInNeedsHelp(String body) =>
    openCheckInTextStatus(body) == OpenCheckInStatus.needsHelp;

final _anyCoordinates = RegExp(r'-?\d{1,2}\.\d{3,},\s?-?\d{1,3}\.\d{3,}');

/// The check-in text [body] with the position added before its id, unless
/// it already names one.
String openCheckInWithPosition(String body, double latitude, double longitude) {
  if (_anyCoordinates.hasMatch(body)) return body;
  final tag = body.lastIndexOf('[fs:');
  if (tag < 0) return body;
  final before = body.substring(0, tag).trimRight();
  return '$before ${_coordinates(latitude, longitude)} ${body.substring(tag)}';
}

String _coordinates(double latitude, double longitude) =>
    '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}';

final _unprintable = RegExp(r'[\u0000-\u001F\u007F-\u009F\u2028\u2029]');

/// [text] on one line, without characters that don't print.
String _clean(String text) =>
    text.replaceAll(_unprintable, ' ').replaceAll(RegExp(' {2,}'), ' ').trim();
