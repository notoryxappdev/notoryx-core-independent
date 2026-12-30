/// What you can ask another node through [SendBinaryRequest] and
/// [SendAnonRequest], and how to read the answers.
///
/// Layouts follow the MeshCore repeater and room server firmware
/// (`examples/simple_repeater/MyMesh.cpp`). Every answer arrives as a
/// [BinaryResponse] push carrying the tag the radio gave the request.
library;

import 'dart:typed_data';

import 'bytes.dart';
import 'commands.dart';
import 'frames.dart';

/// First byte of a request a logged-in client sends to a server.
abstract final class NodeRequestType {
  static const accessList = 0x05;
  static const neighbours = 0x06;
  static const ownerInfo = 0x07;
}

/// First byte of a question a repeater answers without a login.
abstract final class AnonRequestType {
  static const regions = 0x01;
}

/// How a repeater sorts its neighbours before answering.
enum NeighbourOrder {
  newest(0),
  oldest(1),
  strongest(2),
  weakest(3);

  const NeighbourOrder(this.value);

  final int value;
}

/// Bytes of a node's key in neighbour and access list answers.
const nodePrefixSize = 6;

/// Asks a repeater which nodes it hears directly, [count] at a time from
/// [offset]. [nonce] is four bytes that keep repeated requests from looking
/// like the same packet.
Uint8List neighboursRequest({
  required List<int> nonce,
  int offset = 0,
  int count = 0xFF,
  NeighbourOrder order = NeighbourOrder.newest,
}) {
  if (nonce.length != 4) {
    throw ArgumentError.value(nonce.length, 'nonce', 'must be 4 bytes');
  }
  return (FrameWriter()
        ..u8(NodeRequestType.neighbours)
        ..u8(0) // request version
        ..u8(count)
        ..u8(offset)
        ..u8(offset >> 8)
        ..u8(order.value)
        ..u8(nodePrefixSize)
        ..bytes(nonce))
      .toBytes();
}

/// Asks a server who may use it. Only an admin gets an answer.
Uint8List accessListRequest() =>
    Uint8List.fromList(const [NodeRequestType.accessList, 0, 0]);

/// Asks a repeater for its firmware version, name and owner note.
Uint8List ownerInfoRequest() =>
    Uint8List.fromList(const [NodeRequestType.ownerInfo]);

/// Asks a repeater which regions it passes on. The repeater only answers a
/// request that came along a route, and sends its reply back along
/// [replyPath], nearest repeater to it first, with [hashBytes] per hop.
Uint8List regionsRequest({List<int> replyPath = const [], int hashBytes = 1}) {
  if (hashBytes < 1 || hashBytes > 3 || replyPath.length % hashBytes != 0) {
    throw ArgumentError.value(replyPath, 'replyPath');
  }
  return (FrameWriter()
        ..u8(AnonRequestType.regions)
        ..u8(((hashBytes - 1) << 6) | (replyPath.length ~/ hashBytes))
        ..bytes(replyPath))
      .toBytes();
}

/// [route] back to front, a hop at a time, for a reply to travel along.
List<int> reverseRoute(List<int> route, int hashBytes) => [
  for (var i = route.length - hashBytes; i >= 0; i -= hashBytes)
    ...route.sublist(i, i + hashBytes),
];

/// A node a repeater hears directly.
final class Neighbour {
  Neighbour({
    required List<int> prefix,
    required this.secondsAgo,
    required this.snr,
  }) : prefix = toHex(prefix);

  /// The first [nodePrefixSize] bytes of its key, in lowercase hex.
  final String prefix;

  /// How long ago the repeater last heard it.
  final int secondsAgo;

  /// How well, in dB.
  final double snr;
}

/// One answer to [neighboursRequest]: part of the list, and how long the
/// whole list is.
final class NeighbourPage {
  const NeighbourPage({required this.total, required this.neighbours});

  /// Null when [data] isn't such an answer.
  static NeighbourPage? parse(List<int> data) {
    try {
      final r = FrameReader(Uint8List.fromList(data));
      final total = r.u16();
      final count = r.u16();
      return NeighbourPage(
        total: total,
        neighbours: [
          for (var i = 0; i < count; i++)
            Neighbour(
              prefix: r.bytes(nodePrefixSize),
              secondsAgo: r.u32(),
              snr: r.i8() / 4,
            ),
        ],
      );
    } on FormatException {
      return null;
    }
  }

  final int total;
  final List<Neighbour> neighbours;
}

/// Someone a server knows, and what they may do there.
final class AccessEntry {
  AccessEntry({required List<int> prefix, required this.permissions})
    : prefix = toHex(prefix);

  /// The first [nodePrefixSize] bytes of their key, in lowercase hex.
  final String prefix;

  /// The firmware's permission byte. The low two bits are the role.
  final int permissions;

  int get role => permissions & 3;

  /// Reads an answer to [accessListRequest]. The radio pads packets with
  /// zeros, so an all-zero entry ends the list.
  static List<AccessEntry> parseAll(List<int> data) {
    final r = FrameReader(Uint8List.fromList(data));
    final out = <AccessEntry>[];
    while (r.remaining > nodePrefixSize) {
      final prefix = r.bytes(nodePrefixSize);
      final permissions = r.u8();
      if (permissions == 0) break;
      out.add(AccessEntry(prefix: prefix, permissions: permissions));
    }
    return out;
  }
}

/// What a repeater says about itself.
final class OwnerInfo {
  const OwnerInfo({
    required this.firmware,
    required this.name,
    required this.note,
  });

  static OwnerInfo parse(List<int> data) {
    final lines = decodeText(data).split('\n');
    return OwnerInfo(
      firmware: lines.first.trim(),
      name: lines.length > 1 ? lines[1].trim() : '',
      note: lines.skip(2).join('\n').trim(),
    );
  }

  final String firmware;
  final String name;

  /// Whatever the owner wrote, often a way to reach them.
  final String note;
}

/// Which regions a repeater passes on.
final class RepeaterRegions {
  const RepeaterRegions({required this.names, required this.anyRegion});

  /// Reads an answer to [regionsRequest]: the repeater's clock, then the
  /// names with commas between them. `*` stands for posts with no region.
  /// Null when [data] is too short to be one.
  static RepeaterRegions? parse(List<int> data) {
    if (data.length < 4) return null;
    final names = [
      for (final name in decodeText(data.sublist(4)).split(','))
        if (name.trim() case final trimmed when trimmed.isNotEmpty) trimmed,
    ];
    return RepeaterRegions(
      names: [
        for (final name in names)
          if (name != '*') name,
      ],
      anyRegion: names.contains('*'),
    );
  }

  final List<String> names;

  /// Whether it also passes on posts that carry no region.
  final bool anyRegion;
}
