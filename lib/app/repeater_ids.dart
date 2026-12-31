/// Which short IDs are in use, and which are free. A node's ID is the first
/// one, two or three bytes of its public key.
library;

import 'dart:math' as math;

import '../radio/radio.dart';
import 'key_maker.dart' show idStartAllowed;
import 'remembered_nodes.dart';

/// Whether nodes of [type] pass packets on, so that their ID turns up in
/// routes.
bool repeats(NodeType type) =>
    type == NodeType.repeater || type == NodeType.room;

/// [nodes] by ID, in capital letters, for IDs of [bytes] bytes.
Map<String, List<RememberedNode>> idsInUse(
  Iterable<RememberedNode> nodes,
  int bytes,
) {
  final used = <String, List<RememberedNode>>{};
  for (final n in nodes) {
    if (n.publicKey.length < bytes * 2) continue;
    final id = n.publicKey.substring(0, bytes * 2).toUpperCase();
    (used[id] ??= []).add(n);
  }
  return used;
}

/// The IDs more than one node has, the most crowded first.
List<MapEntry<String, List<RememberedNode>>> sharedIds(
  Map<String, List<RememberedNode>> used,
) =>
    [
      for (final e in used.entries)
        if (e.value.length > 1) e,
    ]..sort((a, b) {
      final crowd = b.value.length.compareTo(a.value.length);
      return crowd != 0 ? crowd : a.key.compareTo(b.key);
    });

/// How many IDs of [bytes] bytes a node may have: all but those starting
/// 00 or FF, which the firmware keeps for itself.
int usableIds(int bytes) => 254 << (8 * (bytes - 1));

/// How many usable IDs of [bytes] bytes nobody in [used] has.
int freeIdCount(Map<String, List<RememberedNode>> used, int bytes) =>
    usableIds(bytes) -
    used.keys
        .where((id) => idStartAllowed(int.parse(id.substring(0, 2), radix: 16)))
        .length;

/// Every usable 1 byte ID nobody in [used] has, in order.
List<String> freeOneByteIds(Map<String, List<RememberedNode>> used) => [
  for (var id = 1; id < 0xFF; id++)
    if (_hex(id, 1) case final text when !used.containsKey(text)) text,
];

/// Up to [count] free IDs of [bytes] bytes, picked at random.
List<String> suggestIds(
  Map<String, List<RememberedNode>> used,
  int bytes, {
  int count = 12,
  math.Random? random,
}) {
  final dice = random ?? math.Random.secure();
  if (bytes == 1) {
    final free = freeOneByteIds(used)..shuffle(dice);
    return free.take(count).toList()..sort();
  }
  final out = <String>{};
  // Nearly every pick is free, so this ends long before the limit.
  for (var i = 0; i < count * 50 && out.length < count; i++) {
    final id = _hex(
      (1 + dice.nextInt(254)) << (8 * (bytes - 1)) |
          dice.nextInt(1 << (8 * (bytes - 1))),
      bytes,
    );
    if (!used.containsKey(id)) out.add(id);
  }
  return out.toList()..sort();
}

String _hex(int value, int bytes) =>
    value.toRadixString(16).padLeft(bytes * 2, '0').toUpperCase();

/// Up to six hex digits as typed, in capital letters without spaces, or null
/// if it's something else.
String? cleanIdQuery(String text) {
  final clean = text.replaceAll(RegExp(r'\s'), '').toUpperCase();
  return RegExp(r'^[0-9A-F]{0,6}$').hasMatch(clean) ? clean : null;
}

/// The nodes whose key starts with [query], the newest heard first.
List<RememberedNode> nodesStarting(
  Iterable<RememberedNode> nodes,
  String query,
) {
  final start = query.toLowerCase();
  return [
    for (final n in nodes)
      if (n.publicKey.startsWith(start)) n,
  ]..sort((a, b) {
    final (x, y) = (a.heardAt, b.heardAt);
    if (x == null || y == null) {
      return x == y ? 0 : (x == null ? 1 : -1);
    }
    return y.compareTo(x);
  });
}
