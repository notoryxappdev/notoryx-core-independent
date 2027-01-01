/// How messages to one contact travel: as the radio sees fit, always by
/// flood, or always along one route the person fixed. Kept on this phone,
/// for each radio and contact.
///
/// A call for help never depends on this: [MeshSync] floods it after the
/// first try that nobody confirms.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../data/mesh_store.dart';
import '../radio/radio.dart';

/// The ways a message can travel.
enum RouteMode {
  /// Along the route the radio knows, then by flood.
  automatic,

  /// By flood, every time.
  flood,

  /// Along one route and never by flood.
  keep,
}

/// What was chosen for one contact. With [RouteMode.keep], [path] holds the
/// hop hashes, nearest repeater first, each [hashBytes] long. An empty one
/// means a direct neighbour.
final class NodeRoute {
  const NodeRoute.automatic()
    : mode = RouteMode.automatic,
      path = const [],
      hashBytes = 1;

  const NodeRoute.flood()
    : mode = RouteMode.flood,
      path = const [],
      hashBytes = 1;

  const NodeRoute.keep(this.path, {required this.hashBytes})
    : mode = RouteMode.keep;

  final RouteMode mode;
  final List<int> path;
  final int hashBytes;

  /// [path] with its length as the radio keeps it.
  int get encodedLength => ((hashBytes - 1) << 6) | (path.length ~/ hashBytes);

  /// Whether a contact stored with these two is on this very route.
  bool matches(int outPathLength, List<int> outPath) {
    if (mode != RouteMode.keep || outPath.length < path.length) return false;
    if (path.isEmpty) {
      return outPathLength != pathUnknown && outPathLength & 0x3F == 0;
    }
    if (outPathLength != encodedLength) return false;
    for (var i = 0; i < path.length; i++) {
      if (outPath[i] != path[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is NodeRoute &&
      other.mode == mode &&
      other.hashBytes == hashBytes &&
      toHex(other.path) == toHex(path);

  @override
  int get hashCode => Object.hash(mode, hashBytes, toHex(path));

  Object? _toJson() => switch (mode) {
    RouteMode.automatic => null,
    RouteMode.flood => 'flood',
    RouteMode.keep => {'path': toHex(path), 'size': hashBytes},
  };

  static NodeRoute? _fromJson(Object? json) {
    if (json == 'flood') return const NodeRoute.flood();
    if (json case {'path': final String hex, 'size': final int size}) {
      if (size < 1 || size > 3 || !_hex.hasMatch(hex)) return null;
      final Uint8List path = fromHex(hex);
      if (path.length % size != 0 ||
          path.length > maxPathSize ||
          path.length ~/ size > 63) {
        return null;
      }
      return NodeRoute.keep(path, hashBytes: size);
    }
    return null;
  }
}

final _hex = RegExp(r'^(?:[0-9a-fA-F]{2})*$');

/// The most contacts a choice is kept for, on each radio. More than a radio
/// has room for.
const maxNodeRoutes = 1000;

/// Start of the settings with each radio's choices.
const nodeRoutePrefix = 'node_route:';

/// Reads the stored choices, by public key in lower case hex. Anything
/// unreadable counts as automatic.
Map<String, NodeRoute> decodeNodeRoutes(String? raw) {
  if (raw == null) return const {};
  Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return const {};
  }
  return {
    if (json is Map<String, Object?>)
      for (final MapEntry(:key, :value) in json.entries)
        key: ?NodeRoute._fromJson(value),
  };
}

/// What was chosen for [contact] on [radioKey].
Future<NodeRoute> nodeRoute(
  MeshStore store,
  String radioKey,
  String contact,
) async =>
    decodeNodeRoutes(await store.setting('$nodeRoutePrefix$radioKey'))[contact
        .toLowerCase()] ??
    const NodeRoute.automatic();

/// Lets go of a route kept for [contact] after the person had the radio
/// forget it. Left alone, the next message would bring it right back.
Future<void> releaseKeptRoute(
  MeshStore store,
  String radioKey,
  String contact,
) async {
  if ((await nodeRoute(store, radioKey, contact)).mode == RouteMode.keep) {
    await setNodeRoute(store, radioKey, contact, const NodeRoute.automatic());
  }
}

/// Chooses [route] for [contact] on [radioKey].
Future<void> setNodeRoute(
  MeshStore store,
  String radioKey,
  String contact,
  NodeRoute route,
) => store.changeSetting('$nodeRoutePrefix$radioKey', (raw) {
  final all = {...decodeNodeRoutes(raw)}..remove(contact.toLowerCase());
  if (route.mode != RouteMode.automatic) all[contact.toLowerCase()] = route;
  while (all.length > maxNodeRoutes) {
    all.remove(all.keys.first);
  }
  if (all.isEmpty) return null;
  return jsonEncode({
    for (final MapEntry(:key, :value) in all.entries) key: value._toJson(),
  });
});
