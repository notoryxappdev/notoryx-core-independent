/// The way a message travelled, ready to be drawn step by step: which node
/// each hop is, where it is, and where the moving dot is at any moment.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'hop_names.dart' show hopRangeMetres;
import 'range_rings.dart' show metresBetween;
import 'route_planner.dart' show routeHops;

/// How long the dot takes over one leg, and how long it rests at each stop,
/// at normal speed.
const walkLegTime = Duration(milliseconds: 1100);
const walkRestTime = Duration(milliseconds: 380);

/// The speeds on offer.
const walkSpeeds = [0.5, 1.0, 2.0];

/// How sure the app is of who a stop is and where.
enum StopMatch {
  /// The start or the end of the path.
  end,

  /// One known node has this ID, and it shares its position.
  confirmed,

  /// Several known nodes share this ID, and this one is the likeliest. Or
  /// only this one has it, but nothing proves it's who it says.
  likely,

  /// One known node has this ID, but it shares no position.
  noPosition,

  /// Nobody known has this ID, or it can't be told which of them it is.
  unknown,
}

/// A node hops are matched against. One that is [unproven] came from a file
/// without a valid signature, and the radio never heard it.
typedef WalkNode = ({String publicKey, String name, LatLng? at, bool unproven});

/// One stop on a path.
final class WalkStop {
  const WalkStop({
    required this.id,
    required this.label,
    required this.match,
    this.at,
    this.estimated = false,
    this.unproven = false,
  });

  /// The hop's ID in lower case hex, or empty for the start and the end.
  final String id;
  final String label;
  final StopMatch match;

  /// Where it is, if that's known or could be estimated.
  final LatLng? at;

  /// Whether [at] is worked out from the nodes behind this stop, because it
  /// shares no position itself.
  final bool estimated;

  /// Whether nothing proves the node is who it says it is.
  final bool unproven;

  /// Whether [at] is where the node says it is.
  bool get isSure => at != null && !estimated && match != StopMatch.likely;
}

/// Where the dot is.
typedef WalkMoment = ({
  /// The stop it is at, or on its way to.
  int stop,

  /// The point on the map, or null when no stop has a position.
  LatLng? at,

  /// Whether it rests at [stop] now.
  bool resting,
});

/// One path from its start to its end.
final class PathWalk {
  const PathWalk(this.stops);

  final List<WalkStop> stops;

  int get legs => math.max(0, stops.length - 1);

  /// How long the whole walk takes at normal speed.
  Duration get length => (walkLegTime + walkRestTime) * legs;

  /// How many different places can be drawn.
  int get places => {
    for (final s in stops)
      if (s.at != null) s.at,
  }.length;

  /// Where the dot is drawn at stop [i]: the stop itself or, when it has no
  /// position, the last place before it that has one. Before the first
  /// place, that first place.
  LatLng? spot(int i) {
    for (var j = i; j >= 0; j--) {
      if (stops[j].at case final at?) return at;
    }
    for (var j = i + 1; j < stops.length; j++) {
      if (stops[j].at case final at?) return at;
    }
    return null;
  }

  /// Whether the leg to stop [i] + 1 is a guess: one of its ends is, or a
  /// stop without a position lies between them.
  bool guessed(int i) => !stops[i].isSure || !stops[i + 1].isSure;

  /// The lines to draw. Legs that lead nowhere on the map are left out.
  List<WalkLine> get lines => [
    for (var i = 0; i < legs; i++)
      if ((spot(i), spot(i + 1)) case (final from?, final to?) when from != to)
        (from: from, to: to, guessed: guessed(i)),
  ];

  /// Where the dot is after [time] at normal speed.
  WalkMoment momentAt(Duration time) {
    if (stops.isEmpty) return (stop: 0, at: null, resting: true);
    final each = (walkLegTime + walkRestTime).inMicroseconds;
    final us = math.max(0, time.inMicroseconds);
    final leg = us ~/ each;
    if (leg >= legs) return (stop: legs, at: spot(legs), resting: true);
    final done = (us - leg * each) / walkLegTime.inMicroseconds;
    if (us == 0) return (stop: 0, at: spot(0), resting: true);
    if (done >= 1) return (stop: leg + 1, at: spot(leg + 1), resting: true);
    final from = spot(leg);
    final to = spot(leg + 1);
    return (
      stop: leg + 1,
      at: from == null || to == null
          ? null
          : LatLng(
              from.latitude + (to.latitude - from.latitude) * done,
              from.longitude + (to.longitude - from.longitude) * done,
            ),
      resting: false,
    );
  }

  /// The time at which the dot rests at stop [i].
  Duration timeOf(int i) {
    final stop = i.clamp(0, legs);
    return stop == 0
        ? Duration.zero
        : (walkLegTime + walkRestTime) * stop - walkRestTime;
  }
}

/// A line on the map between two places.
typedef WalkLine = ({LatLng from, LatLng to, bool guessed});

/// The same line in either direction has the same key.
String walkLineKey(WalkLine line) {
  String text(LatLng p) => '${p.latitude},${p.longitude}';
  final a = text(line.from), b = text(line.to);
  return a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';
}

/// The lines more than one of [walks] uses, by [walkLineKey].
Set<String> sharedLines(List<PathWalk> walks) {
  final seen = <String>{};
  final shared = <String>{};
  for (final walk in walks) {
    for (final key in {for (final l in walk.lines) walkLineKey(l)}) {
      if (!seen.add(key)) shared.add(key);
    }
  }
  return shared;
}

/// Matches [hops] (IDs in hex, in the order travelled) against [nodes] and
/// puts the start and the end around them.
///
/// Only repeaters and rooms belong in [nodes]: nobody else passes messages
/// on. When several share an ID, the one nearest the hop before is taken,
/// if it is within [hopRangeMetres]. [named] holds names the person gave to
/// hops nobody known matches. [estimate] places a hop with no position from
/// the contacts behind it, when it's given.
PathWalk buildWalk({
  required ({String label, LatLng? at}) start,
  required List<String> hops,
  required ({String label, LatLng? at}) end,
  required List<WalkNode> nodes,
  Map<String, String> named = const {},
  LatLng? Function(String hash)? estimate,
}) {
  final stops = <WalkStop>[
    WalkStop(id: '', label: start.label, match: StopMatch.end, at: start.at),
  ];
  var before = start.at;
  for (final hop in hops) {
    var stop = _match(hop.toLowerCase(), nodes, before ?? end.at, named);
    if (stop.at == null) {
      if (estimate?.call(stop.id) case final at?) {
        stop = WalkStop(
          id: stop.id,
          label: stop.label,
          match: stop.match,
          at: at,
          estimated: true,
          unproven: stop.unproven,
        );
      }
    }
    stops.add(stop);
    before = stop.at ?? before;
  }
  stops.add(
    WalkStop(id: '', label: end.label, match: StopMatch.end, at: end.at),
  );
  return PathWalk(stops);
}

WalkStop _match(
  String id,
  List<WalkNode> nodes,
  LatLng? near,
  Map<String, String> named,
) {
  final matches = {
    for (final n in nodes)
      if (n.publicKey.toLowerCase().startsWith(id))
        n.publicKey.toLowerCase(): n,
  }.values.toList();
  WalkStop unknown() => WalkStop(
    id: id,
    label: named[id] ?? id.toUpperCase(),
    match: StopMatch.unknown,
  );
  double away(WalkNode n) => near == null ? 0 : metresBetween(near, n.at!);
  if (matches.length == 1) {
    final node = matches.single;
    if (node.at == null) {
      return WalkStop(
        id: id,
        label: node.name,
        match: StopMatch.noPosition,
        unproven: node.unproven,
      );
    }
    // Too far off to be the one that passed it on.
    if (away(node) > hopRangeMetres) return unknown();
    return WalkStop(
      id: id,
      label: node.name,
      match: node.unproven ? StopMatch.likely : StopMatch.confirmed,
      at: node.at,
      unproven: node.unproven,
    );
  }
  // With nothing to measure from, several can't be told apart.
  if (near == null) return unknown();
  final placed =
      [
        for (final n in matches)
          if (n.at != null && away(n) <= hopRangeMetres) n,
      ]..sort(
        // What the radio heard itself goes before what only a file says.
        (a, b) => a.unproven == b.unproven
            ? away(a).compareTo(away(b))
            : a.unproven
            ? 1
            : -1,
      );
  if (placed.isEmpty) return unknown();
  return WalkStop(
    id: id,
    label: named[id] ?? placed.first.name,
    match: StopMatch.likely,
    at: placed.first.at,
    unproven: placed.first.unproven,
  );
}

/// Where hop [hash] probably is: the middle of the [contacts] whose route
/// ends with it. Null when none of them shares a position.
LatLng? estimatedHopPosition(String hash, List<Contact> contacts) {
  final id = hash.toLowerCase();
  var lat = 0.0, lon = 0.0, count = 0;
  for (final c in contacts) {
    final last = routeHops(c)?.lastOrNull;
    final at = usablePosition(c.latitude, c.longitude);
    if (last == null || at == null) continue;
    if (!last.startsWith(id) && !id.startsWith(last)) continue;
    lat += at.latitude;
    lon += at.longitude;
    count++;
  }
  return count == 0 ? null : LatLng(lat / count, lon / count);
}

/// A position that can be drawn, or null for none, 0,0 or nonsense.
LatLng? usablePosition(double? lat, double? lon) =>
    lat == null ||
        lon == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        (lat == 0 && lon == 0) ||
        lat.abs() > 90 ||
        lon.abs() > 180
    ? null
    : LatLng(lat, lon);

/// The repeaters and rooms among what a radio knows, for [buildWalk].
/// [unproven] holds the keys of imported nodes nothing vouches for.
List<WalkNode> walkNodes(
  List<Contact> contacts,
  List<DiscoveredData> discovered, {
  required Set<String> unproven,
}) {
  bool relays(int type) =>
      type == NodeType.repeater.value || type == NodeType.room.value;
  return [
    for (final c in contacts)
      if (relays(c.type))
        (
          publicKey: c.publicKey,
          name: c.name,
          at: usablePosition(c.latitude, c.longitude),
          unproven: false,
        ),
    for (final d in discovered)
      if (relays(d.type))
        (
          publicKey: d.publicKey,
          name: d.name,
          at: usablePosition(d.latitude, d.longitude),
          unproven: unproven.contains(d.publicKey),
        ),
  ];
}

// Names given to unknown hops

const _hopLabels = 'hop_labels:';

/// The most hop names kept for one radio, and the longest one.
const maxHopLabels = 300;
const maxHopLabelLength = 40;

Map<String, String> _decodeLabels(String? raw) {
  if (raw == null) return const {};
  try {
    if (jsonDecode(raw) case final Map<String, Object?> json) {
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is String) key: value,
      };
    }
  } on FormatException {
    // Unreadable: start again.
  }
  return const {};
}

/// The names the person gave to hops nobody known matches, by ID.
final hopLabelsProvider = StreamProvider.family<Map<String, String>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const {},
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix('$_hopLabels$radioKey')
        .map((s) => _decodeLabels(s[''])),
  ),
);

/// Names hop [id]. An empty [name] takes the name away.
Future<void> nameHop(
  MeshStore store,
  String radioKey,
  String id,
  String name,
) => store.changeSetting('$_hopLabels$radioKey', (raw) {
  final labels = {..._decodeLabels(raw)}..remove(id.toLowerCase());
  final clean = name.trim();
  if (clean.isNotEmpty) {
    labels[id.toLowerCase()] = String.fromCharCodes(
      clean.runes.take(maxHopLabelLength),
    );
  }
  while (labels.length > maxHopLabels) {
    labels.remove(labels.keys.first);
  }
  return labels.isEmpty ? null : jsonEncode(labels);
});

const _animationOff = 'path_animation_off';

/// Whether the person turned the moving dot off.
final walkAnimationOffProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_animationOff)
      .map((s) => s[''] == '1'),
);

Future<void> setWalkAnimationOff(MeshStore store, {required bool off}) => off
    ? store.saveSetting(_animationOff, '1')
    : store.removeSetting(_animationOff);
