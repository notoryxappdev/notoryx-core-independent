/// Cursor on Target, the position format TAK apps and servers speak:
/// writing an event for a mesh node, and reading events others send.
///
/// Reading is done by a small reader of its own that takes what it can use
/// and never throws, whatever arrives.
library;

import 'dart:convert';

import '../radio/radio.dart';

/// What every uid this app sends begins with.
const takUidPrefix = 'MESHCORE-';

/// How long a sent position stays valid.
const takStaleAfter = Duration(minutes: 3);

/// The longest datagram that is read at all.
const takMaxDatagram = 8192;

/// The longest a position from outside may claim to stay valid. Short, so
/// made up positions can't sit on the map for a day.
const takLongestStale = Duration(hours: 1);

/// The uid of the node with public key [nodeKey] (hex).
String takUid(String nodeKey) =>
    '$takUidPrefix${nodeKey.length > 16 ? nodeKey.substring(0, 16) : nodeKey}';

/// The Cursor on Target type for a node of [type]. People and this radio
/// are ground units, repeaters and room servers are infrastructure.
String takType(NodeType type) => switch (type) {
  NodeType.repeater => 'a-f-G-I-U-T',
  NodeType.room => 'a-f-G-I-B',
  NodeType.sensor => 'a-f-G-E-S',
  _ => 'a-f-G-U-C',
};

/// The node's kind in English, for an event's remarks.
String takKindWord(NodeType type) => switch (type) {
  NodeType.repeater => 'Repeater',
  NodeType.room => 'Room server',
  NodeType.sensor => 'Sensor',
  _ => 'Person',
};

/// One Cursor on Target event (version 2.0) placing a mesh node.
String cotEvent({
  required String nodeKey,
  required String name,
  required NodeType type,
  required double latitude,
  required double longitude,
  required DateTime now,
  required String remarks,
}) {
  final time = _cotTime(now);
  final stale = _cotTime(now.add(takStaleAfter));
  return '<?xml version="1.0" encoding="UTF-8"?>'
      '<event version="2.0" uid="${xmlEscape(takUid(nodeKey))}" '
      'type="${takType(type)}" time="$time" start="$time" stale="$stale" '
      'how="m-g">'
      '<point lat="${latitude.toStringAsFixed(6)}" '
      'lon="${longitude.toStringAsFixed(6)}" '
      'hae="9999999" ce="9999999" le="9999999"/>'
      '<detail><contact callsign="${xmlEscape(name)}"/>'
      '<remarks>${xmlEscape(remarks)}</remarks></detail>'
      '</event>';
}

/// [t] in UTC to the millisecond. Readers of this format expect no more
/// than three digits after the seconds.
String _cotTime(DateTime t) => DateTime.fromMillisecondsSinceEpoch(
  t.millisecondsSinceEpoch,
  isUtc: true,
).toIso8601String();

/// Characters XML 1.0 has no way to carry.
final _notXml = RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]');

/// [text] made safe inside XML text or an attribute.
String xmlEscape(String text) => text
    .replaceAll(_notXml, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// One opening tag found by [readXmlTags]: its name without any prefix,
/// and its attributes.
typedef XmlTag = ({String name, Map<String, String> attributes});

/// The opening tags in [xml], in order. Comments, declarations, text and
/// closing tags are skipped, and anything broken is left out rather than
/// reported. Reads at most [maxTags] tags.
List<XmlTag> readXmlTags(String xml, {int maxTags = 256}) {
  final tags = <XmlTag>[];
  var i = 0;
  while (tags.length < maxTags) {
    i = xml.indexOf('<', i);
    if (i < 0 || i + 1 >= xml.length) break;
    if (xml.startsWith('<!--', i)) {
      i = _after(xml, '-->', i + 4);
    } else if (xml.startsWith('<![CDATA[', i)) {
      i = _after(xml, ']]>', i + 9);
    } else if (xml.startsWith('<?', i)) {
      i = _after(xml, '?>', i + 2);
    } else if (xml[i + 1] == '!' || xml[i + 1] == '/') {
      i = _after(xml, '>', i + 2);
    } else {
      final (tag, next) = _readTag(xml, i + 1);
      if (tag != null) tags.add(tag);
      i = next;
    }
  }
  return tags;
}

/// Where reading goes on after the next [end] from [from]: past it, or at
/// the end of [xml] when it never comes.
int _after(String xml, String end, int from) {
  final at = xml.indexOf(end, from);
  return at < 0 ? xml.length : at + end.length;
}

bool _isSpace(String c) => c == ' ' || c == '\t' || c == '\n' || c == '\r';

/// Reads the tag whose name starts at [start]. Returns it, or null when it
/// is broken, with where to read on.
(XmlTag?, int) _readTag(String xml, int start) {
  var i = start;
  bool more() => i < xml.length;
  while (more() && !_isSpace(xml[i]) && xml[i] != '>' && xml[i] != '/') {
    if (xml[i] == '<') return (null, i);
    i++;
  }
  var name = xml.substring(start, i);
  final colon = name.lastIndexOf(':');
  if (colon >= 0) name = name.substring(colon + 1);
  final attributes = <String, String>{};
  while (more()) {
    while (more() && (_isSpace(xml[i]) || xml[i] == '/')) {
      i++;
    }
    if (!more()) break;
    if (xml[i] == '>') {
      i++;
      return (name.isEmpty ? null : (name: name, attributes: attributes), i);
    }
    if (xml[i] == '<') return (null, i);
    final keyStart = i;
    while (more() &&
        xml[i] != '=' &&
        xml[i] != '>' &&
        xml[i] != '<' &&
        !_isSpace(xml[i])) {
      i++;
    }
    final key = xml.substring(keyStart, i);
    while (more() && _isSpace(xml[i])) {
      i++;
    }
    if (!more() || xml[i] != '=') {
      // A name with no value: skip it, but always move on.
      if (i == keyStart) i++;
      continue;
    }
    i++;
    while (more() && _isSpace(xml[i])) {
      i++;
    }
    if (!more()) break;
    final quote = xml[i];
    if (quote != '"' && quote != "'") return (null, i);
    final end = xml.indexOf(quote, i + 1);
    if (end < 0) return (null, xml.length);
    if (attributes.length < 32 && key.isNotEmpty) {
      attributes.putIfAbsent(key, () => xmlUnescape(xml.substring(i + 1, end)));
    }
    i = end + 1;
  }
  // The tag never closed.
  return (null, xml.length);
}

final _entity = RegExp(r'&(#x[0-9A-Fa-f]{1,6}|#[0-9]{1,7}|[A-Za-z]{2,4});');

/// [text] with the XML entities this reader knows turned back into
/// characters. Unknown ones stay as they are.
String xmlUnescape(String text) => text.replaceAllMapped(_entity, (m) {
  final name = m.group(1)!;
  switch (name) {
    case 'amp':
      return '&';
    case 'lt':
      return '<';
    case 'gt':
      return '>';
    case 'quot':
      return '"';
    case 'apos':
      return "'";
  }
  if (!name.startsWith('#')) return m.group(0)!;
  final code = name.startsWith('#x')
      ? int.tryParse(name.substring(2), radix: 16)
      : int.tryParse(name.substring(1));
  if (code == null ||
      code <= 0 ||
      code > 0x10FFFF ||
      (code >= 0xD800 && code <= 0xDFFF)) {
    return m.group(0)!;
  }
  return String.fromCharCode(code);
});

/// A position someone else sent as Cursor on Target. Nothing in it is
/// checked: anyone on the network can send one.
final class TakContact {
  const TakContact({
    required this.uid,
    required this.type,
    required this.latitude,
    required this.longitude,
    required this.callsign,
    required this.stale,
  });

  final String uid;

  /// The sender's type code, such as `a-f-G-U-C`. Empty when none came.
  final String type;
  final double latitude;
  final double longitude;

  /// The name to show: the callsign, or the uid when there is none.
  final String callsign;

  /// When this position stops counting.
  final DateTime stale;

  @override
  bool operator ==(Object other) =>
      other is TakContact &&
      other.uid == uid &&
      other.type == type &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.callsign == callsign &&
      other.stale == stale;

  @override
  int get hashCode =>
      Object.hash(uid, type, latitude, longitude, callsign, stale);
}

final _unprintable = RegExp(r'[\u0000-\u001F\u007F-\u009F\u2028\u2029]');

String _tidy(String text, int longest) {
  final clean = text.replaceAll(_unprintable, ' ').trim();
  if (clean.length <= longest) return clean;
  var cut = clean.substring(0, longest);
  // Never leave half of a character that takes two code units.
  final last = cut.codeUnitAt(cut.length - 1);
  if (last >= 0xD800 && last <= 0xDBFF) cut = cut.substring(0, cut.length - 1);
  return cut;
}

/// Reads one Cursor on Target event from a datagram. Null when it is too
/// long, isn't an event, lacks a uid or a real position, or is already
/// stale at [now]. An event with no stale time counts for
/// [takStaleAfter], and none counts for longer than [takLongestStale].
TakContact? parseCotEvent(List<int> datagram, {required DateTime now}) {
  if (datagram.isEmpty || datagram.length > takMaxDatagram) return null;
  final xml = utf8.decode(datagram, allowMalformed: true);
  final tags = readXmlTags(xml);
  final start = tags.indexWhere((t) => t.name == 'event');
  if (start < 0) return null;
  final event = tags[start];
  XmlTag? point;
  XmlTag? contact;
  for (final tag in tags.skip(start + 1)) {
    if (tag.name == 'event') break;
    if (tag.name == 'point') point ??= tag;
    if (tag.name == 'contact') contact ??= tag;
  }
  if (point == null) return null;
  final uid = _tidy(event.attributes['uid'] ?? '', 128);
  if (uid.isEmpty) return null;
  final latitude = _number(point.attributes['lat']);
  final longitude = _number(point.attributes['lon']);
  if (latitude == null || longitude == null) return null;
  if (latitude.abs() > 90 || longitude.abs() > 180) return null;
  final latest = now.add(takLongestStale);
  var stale =
      DateTime.tryParse((event.attributes['stale'] ?? '').trim())?.toUtc() ??
      now.add(takStaleAfter);
  if (stale.isAfter(latest)) stale = latest;
  if (!stale.isAfter(now)) return null;
  final callsign = _tidy(contact?.attributes['callsign'] ?? '', 64);
  return TakContact(
    uid: uid,
    type: _tidy(event.attributes['type'] ?? '', 32),
    latitude: latitude,
    longitude: longitude,
    callsign: callsign.isEmpty ? uid : callsign,
    stale: stale,
  );
}

double? _number(String? text) {
  if (text == null || text.length > 32) return null;
  final value = double.tryParse(text.trim());
  return value == null || !value.isFinite ? null : value;
}

/// Whether [uid] is one this app (or another copy of it) sends, which the
/// map already shows as a mesh node.
bool isOwnTakUid(String uid) =>
    uid.toUpperCase().startsWith(takUidPrefix.toUpperCase());
