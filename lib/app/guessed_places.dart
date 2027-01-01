/// A guess where nodes are that share no position: near the repeaters they
/// were heard through.
///
/// A guess is only ever drawn, searched and listed, and always says it is
/// one. It has a type of its own, without a latitude or longitude that
/// anything else would read, so that it can't end up in a compass, a zone
/// alert, an SOS, an export or anything that is sent.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'map_view.dart';
import 'node_journal.dart' show advertIn;
import 'place_post.dart' show realPlace;
import 'range_rings.dart' show metresBetween, pointAt;
import 'remembered_nodes.dart';
import 'repeater_ids.dart' show repeats;
import 'safety.dart' show safetyClockProvider;

/// Guesses are drawn from this zoom in.
const guessesFromZoom = 12.0;

/// How lately a node must have been heard to be guessed at.
const guessKeep = Duration(hours: 24);

/// How far a repeater is likely heard, in metres. Two that both heard a
/// node are at most twice this far apart.
const likelyRangeMetres = 30000.0;

/// How far from a single repeater a guess is drawn, in metres.
const guessFromOne = 330.0;

/// The most nodes, and repeaters for each, whose ways are remembered.
const _maxNodes = 500, _maxHops = 8;

/// Where a node without a position may be.
final class GuessedPlace {
  const GuessedPlace({
    required this.node,
    required this.about,
    required this.near,
  });

  final RememberedNode node;

  /// The middle of where it may be. Not a position of the node.
  final LatLng about;

  /// The repeaters it was heard through, by name.
  final List<String> near;

  /// Whether more than one repeater speaks for it.
  bool get better => near.length > 1;

  /// [about] as it is shown: rough, and with a sign that it is a guess.
  String get digits =>
      '~${about.latitude.toStringAsFixed(3)}, '
      '${about.longitude.toStringAsFixed(3)}';
}

/// The repeaters nearest to each node, by the short ID a path gives them
/// (small hex letters), with when they were last seen there.
typedef NearestHops = Map<String, Map<String, DateTime>>;

/// The ID of the repeater nearest to the node [c] on the radio's route to
/// it, or null when there is none.
String? lastHopOf(Contact c) {
  final length = c.outPathLength;
  if (length < 0 || length == pathUnknown) return null;
  final hops = length & 0x3F, size = (length >> 6) + 1;
  if (hops == 0 || size > 3 || c.outPath.length < hops * size) return null;
  return toHex(c.outPath.sublist((hops - 1) * size, hops * size)).toLowerCase();
}

/// A whole number that is always the same for [text].
int _steady(String text) {
  var hash = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

/// The plain average of [all], also across the line where the longitude
/// starts over.
LatLng middleOf(List<LatLng> all) {
  final first = all.first.longitude;
  var lat = 0.0, lon = 0.0;
  for (final p in all) {
    lat += p.latitude;
    lon += (p.longitude - first + 540) % 360 - 180;
  }
  final east = first + lon / all.length;
  return LatLng(lat / all.length, (east + 540) % 360 - 180);
}

/// Guesses for the [nodes] that share no position and were heard in the
/// last day.
///
/// A short ID that more than one repeater has says nothing, so it is left
/// out. So are repeaters too far from the rest for all to have heard it.
List<GuessedPlace> guessPlaces({
  required List<RememberedNode> nodes,
  required NearestHops hops,
  required DateTime now,
}) {
  final relays = [
    for (final n in nodes)
      if (repeats(n.type)) n,
  ];
  final found = <String, RememberedNode?>{};
  RememberedNode? relay(String id) => found.putIfAbsent(id, () {
    final having = relays.where((r) => r.publicKey.startsWith(id)).take(2);
    return having.length == 1 ? having.single : null;
  });

  final out = <GuessedPlace>[];
  for (final node in nodes) {
    final heard = node.heardAt;
    if (node.position != null ||
        heard == null ||
        now.difference(heard) > guessKeep) {
      continue;
    }
    final ids =
        (hops[node.publicKey] ?? const {}).entries
            .where((e) => now.difference(e.value) <= guessKeep)
            .toList()
          ..sort((a, b) {
            final newest = b.value.compareTo(a.value);
            return newest != 0 ? newest : a.key.compareTo(b.key);
          });
    final anchors = <String, RememberedNode>{};
    for (final e in ids) {
      if (relay(e.key) case final r?
          when r.publicKey != node.publicKey &&
              r.position != null &&
              realPlace(r.position!)) {
        anchors.putIfAbsent(r.publicKey, () => r);
      }
    }
    if (anchors.isEmpty) continue;
    final near = _together([...anchors.values]);
    final key = node.publicKey;
    final turn = _steady(key) % 360;
    final single = near.length == 1;
    out.add(
      GuessedPlace(
        node: node,
        about: pointAt(
          middleOf([for (final r in near) r.position!]),
          single ? guessFromOne : 80.0 + _steady('$key+') % 41,
          turn.toDouble(),
        ),
        near: [for (final r in near) r.name],
      ),
    );
  }
  return out;
}

/// The largest group of [anchors] that could all have heard one node; the
/// most lately heard comes first and wins a tie.
List<RememberedNode> _together(List<RememberedNode> anchors) {
  var best = const <RememberedNode>[];
  for (final centre in anchors) {
    final group = <RememberedNode>[centre];
    for (final other in anchors) {
      if (!identical(other, centre) &&
          group.every(
            (g) =>
                metresBetween(g.position!, other.position!) <=
                2 * likelyRangeMetres,
          )) {
        group.add(other);
      }
    }
    if (group.length > best.length) best = group;
  }
  return best;
}

// What was heard

String _hopsKey(String radioKey) => 'map.nearest_hops:$radioKey';

NearestHops _readHops(String? raw) {
  if (raw == null) return const {};
  Object? j;
  try {
    j = jsonDecode(raw);
  } on FormatException {
    return const {};
  }
  return {
    if (j is Map<String, Object?>)
      for (final MapEntry(:key, :value) in j.entries)
        if (value is Map<String, Object?>)
          key: {
            for (final e in value.entries)
              if (e.value case final int at)
                e.key: DateTime.fromMillisecondsSinceEpoch(at),
          },
  };
}

/// [raw] with the repeater [hop] next to the node [nodeKey] at [now], and
/// without what is too old. Null when that isn't worth writing.
String? withNearestHop(
  String? raw, {
  required String nodeKey,
  required String hop,
  required DateTime now,
}) {
  final all = _readHops(raw);
  final known = all[nodeKey]?[hop];
  if (known != null && now.difference(known).abs() < const Duration(hours: 1)) {
    return null;
  }
  // The newest stand at the end, so the oldest go first.
  final next = <String, Map<String, DateTime>>{};
  for (final MapEntry(:key, :value) in all.entries) {
    final fresh = {
      for (final e in value.entries)
        if (now.difference(e.value).abs() <= guessKeep) e.key: e.value,
    };
    if (key != nodeKey && fresh.isNotEmpty) next[key] = fresh;
  }
  final mine = {
    for (final e in (all[nodeKey] ?? const <String, DateTime>{}).entries)
      if (e.key != hop && now.difference(e.value).abs() <= guessKeep)
        e.key: e.value,
    hop: now,
  };
  while (mine.length > _maxHops) {
    mine.remove(mine.keys.first);
  }
  next[nodeKey] = mine;
  while (next.length > _maxNodes) {
    next.remove(next.keys.first);
  }
  return jsonEncode({
    for (final e in next.entries)
      e.key: {
        for (final h in e.value.entries) h.key: h.value.millisecondsSinceEpoch,
      },
  });
}

/// Notes which repeater stands next to each node whose advert is heard,
/// while guesses are turned on.
final nearestHopRecorderProvider = Provider<void>((ref) {
  if (!(ref.watch(mapViewProvider).value?.guesses ?? false)) return;
  final state = ref.watch(connectionProvider);
  if (state is! Connected) return;
  final store = ref.read(storeProvider);
  final radioKey = state.radio.key;
  final sub = state.sync.heard.listen((rx) async {
    final heard = advertIn(rx);
    if (heard == null || heard.advert.publicKey == radioKey) return;
    final (:header, :advert) = heard;
    // The first repeater on a flooded packet's way is the one by the sender.
    if (header.hopCount == 0 ||
        (header.route != RouteKind.flood &&
            header.route != RouteKind.transportFlood)) {
      return;
    }
    final now = ref.read(safetyClockProvider)();
    try {
      await store.changeSetting(
        _hopsKey(radioKey),
        (raw) =>
            withNearestHop(
              raw,
              nodeKey: advert.publicKey.toLowerCase(),
              hop: header.hops.first.toLowerCase(),
              now: now,
            ) ??
            raw,
      );
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('guessed places: $e');
    }
  });
  ref.onDispose(sub.cancel);
});

final _nearestHopsProvider = StreamProvider.autoDispose
    .family<NearestHops, String>(
      (ref, radioKey) => uncovered(
        ref,
        const {},
        () => ref
            .watch(storeProvider)
            .watchSettingsWithPrefix(_hopsKey(radioKey))
            .map((m) => _readHops(m[''])),
      ),
    );

/// The guesses for a radio: none while they are turned off or the cover is
/// up.
final guessedPlacesProvider = Provider.autoDispose
    .family<List<GuessedPlace>, String>((ref, radioKey) {
      if (ref.watch(coverModeProvider)) return const [];
      if (!(ref.watch(mapViewProvider).value?.guesses ?? false)) {
        return const [];
      }
      final nodes = ref.watch(rememberedNodesProvider(radioKey));
      final now = ref.read(safetyClockProvider)();
      final hops = <String, Map<String, DateTime>>{
        for (final MapEntry(:key, :value)
            in (ref.watch(_nearestHopsProvider(radioKey)).value ?? const {})
                .entries)
          key: {...value},
      };
      // The radio's own route to a contact says it too, as of when the
      // contact was last heard.
      final heard = {for (final n in nodes) n.publicKey: n.heardAt};
      for (final c
          in ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[]) {
        final key = c.publicKey.toLowerCase();
        final hop = lastHopOf(c);
        final at = heard[key];
        if (hop != null && at != null) {
          (hops[key] ??= {}).putIfAbsent(hop, () => at);
        }
      }
      return guessPlaces(nodes: nodes, hops: hops, now: now);
    });
