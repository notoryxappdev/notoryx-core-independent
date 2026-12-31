/// Just enough DNS service discovery to find radios on the local network:
/// writes the questions, and reads the answers.
///
/// Anything on the network can send an answer, so reading one never throws,
/// never follows a name in circles and keeps only a few short records.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Where questions go, and answers to everyone come from.
const mdnsGroup = '224.0.0.251';
const mdnsPort = 5353;

/// The most records read from one datagram.
const mdnsMaxRecords = 64;

/// The longest datagram looked at.
const mdnsMaxBytes = 9000;

/// The record types used here.
abstract final class MdnsType {
  static const a = 1;
  static const ptr = 12;
  static const txt = 16;
  static const aaaa = 28;
  static const srv = 33;
}

/// One answer. [name] is in lower case.
sealed class MdnsRecord {
  const MdnsRecord(this.name, {required this.gone});

  final String name;

  /// Whether the sender takes it back (a lifetime of 0).
  final bool gone;
}

/// [name] is offered by [target], in the spelling it came in.
final class MdnsPointer extends MdnsRecord {
  const MdnsPointer(super.name, this.target, {required super.gone});

  final String target;
}

/// The offer [name] runs on [host] (lower case) at [port].
final class MdnsService extends MdnsRecord {
  const MdnsService(super.name, this.host, this.port, {required super.gone});

  final String host;
  final int port;
}

/// What the offer [name] says about itself.
final class MdnsText extends MdnsRecord {
  const MdnsText(super.name, this.entries, {required super.gone});

  /// By key, in lower case.
  final Map<String, String> entries;
}

/// The host [name] is at [address], 4 or 16 bytes.
final class MdnsAddress extends MdnsRecord {
  const MdnsAddress(super.name, this.address, {required super.gone});

  final Uint8List address;
}

/// A question about each (name, [MdnsType]) in [asked].
Uint8List mdnsQuestion(List<(String, int)> asked) {
  final out = BytesBuilder()
    ..add([0, 0, 0, 0, asked.length >> 8, asked.length & 0xFF])
    ..add([0, 0, 0, 0, 0, 0]);
  for (final (name, type) in asked) {
    // An offer's name may hold dots of its own, all in its first label.
    for (final label in _labels(name)) {
      final bytes = utf8.encode(label);
      final length = bytes.length > 63 ? 63 : bytes.length;
      if (length == 0) continue;
      out
        ..addByte(length)
        ..add(bytes.sublist(0, length));
    }
    out.add([0, type >> 8, type & 0xFF, 0, 1]);
  }
  return out.toBytes();
}

/// Splits [name] into labels, keeping the first part of an offer such as
/// `Ridge v1.2._meshcore._tcp.local` in one piece.
List<String> _labels(String name) {
  final service = name.indexOf('._');
  if (service <= 0) return name.split('.');
  return [
    name.substring(0, service),
    ...name.substring(service + 1).split('.'),
  ];
}

/// The records in one datagram that are of a known type. Empty for a
/// question or anything that can't be read; what came before the first
/// damaged record still counts.
List<MdnsRecord> parseMdns(Uint8List data) {
  if (data.length < 12 || data.length > mdnsMaxBytes) return const [];
  final view = ByteData.sublistView(data);
  if (view.getUint16(2) & 0x8000 == 0) return const [];
  final records = <MdnsRecord>[];
  try {
    var at = 12;
    final questions = view.getUint16(4);
    if (questions > mdnsMaxRecords) return const [];
    for (var i = 0; i < questions; i++) {
      at = _readName(data, at).$2 + 4;
    }
    final count = view.getUint16(6) + view.getUint16(8) + view.getUint16(10);
    for (var i = 0; i < count && i < mdnsMaxRecords; i++) {
      final (name, after) = _readName(data, at);
      final type = view.getUint16(after);
      final gone = view.getUint32(after + 4) == 0;
      final length = view.getUint16(after + 8);
      final start = after + 10;
      final end = start + length;
      if (end > data.length) break;
      final record = _record(
        data,
        view,
        name: name.toLowerCase(),
        type: type,
        gone: gone,
        start: start,
        end: end,
      );
      if (record != null) records.add(record);
      at = end;
    }
  } on Object {
    // Cut short or nonsense: what was read so far stands.
  }
  return records;
}

MdnsRecord? _record(
  Uint8List data,
  ByteData view, {
  required String name,
  required int type,
  required bool gone,
  required int start,
  required int end,
}) => switch (type) {
  MdnsType.ptr => MdnsPointer(name, _readName(data, start).$1, gone: gone),
  MdnsType.srv when end - start >= 7 => MdnsService(
    name,
    _readName(data, start + 6).$1.toLowerCase(),
    view.getUint16(start + 4),
    gone: gone,
  ),
  MdnsType.txt => MdnsText(name, _entries(data, start, end), gone: gone),
  MdnsType.a when end - start == 4 => MdnsAddress(
    name,
    data.sublist(start, end),
    gone: gone,
  ),
  MdnsType.aaaa when end - start == 16 => MdnsAddress(
    name,
    data.sublist(start, end),
    gone: gone,
  ),
  _ => null,
};

/// The `key=value` entries between [start] and [end], at most 16.
Map<String, String> _entries(Uint8List data, int start, int end) {
  final entries = <String, String>{};
  var at = start;
  while (at < end && entries.length < 16) {
    final length = data[at];
    if (at + 1 + length > end) break;
    final text = utf8.decode(
      Uint8List.sublistView(data, at + 1, at + 1 + length),
      allowMalformed: true,
    );
    final equals = text.indexOf('=');
    if (equals > 0) {
      entries.putIfAbsent(
        text.substring(0, equals).toLowerCase(),
        () => text.substring(equals + 1),
      );
    }
    at += 1 + length;
  }
  return entries;
}

/// The name at [at] and where it ends. Names can point back into the
/// datagram; each jump must go backwards, so there is always an end.
(String, int) _readName(Uint8List data, int at) {
  final labels = <String>[];
  var length = 0;
  int? end;
  var earliest = at;
  while (true) {
    final size = data[at];
    if (size == 0) {
      end ??= at + 1;
      break;
    }
    if (size & 0xC0 == 0xC0) {
      final target = (size & 0x3F) << 8 | data[at + 1];
      end ??= at + 2;
      if (target >= earliest) throw const FormatException('name in circles');
      at = earliest = target;
      continue;
    }
    if (size & 0xC0 != 0) throw const FormatException('unknown label');
    length += size + 1;
    if (length > 255) throw const FormatException('name too long');
    labels.add(
      utf8.decode(
        Uint8List.sublistView(data, at + 1, at + 1 + size),
        allowMalformed: true,
      ),
    );
    at += 1 + size;
  }
  return (labels.join('.'), end);
}
