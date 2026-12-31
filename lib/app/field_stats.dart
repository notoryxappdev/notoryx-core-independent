/// Figures about the mesh around a radio, from every node the app remembers
/// for it: who is around, what kinds, how far, and what needs a look.
library;

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../radio/radio.dart';
import 'battery_watch.dart';
import 'compass.dart';
import 'connection.dart';
import 'csv.dart';
import 'node_journal.dart';
import 'range_rings.dart' show metresBetween;
import 'remembered_nodes.dart';
import 'safety.dart' show safetyClockProvider;

/// How far back the figures look.
enum FieldRange {
  hour(Duration(hours: 1), Duration(minutes: 5)),
  day(Duration(hours: 24), Duration(hours: 1)),
  week(Duration(days: 7), Duration(days: 1)),
  month(Duration(days: 30), Duration(days: 1)),
  all(null, Duration(days: 1));

  const FieldRange(this.span, this.bar);

  /// Null for everything there is.
  final Duration? span;

  /// What one bar of the chart covers.
  final Duration bar;

  /// How many bars there are. Older nodes are left off the chart for [all].
  int get bars => switch (this) {
    hour => 12,
    day => 24,
    week => 7,
    month || all => 30,
  };
}

/// How long ago a node was last heard.
enum HeardGroup { quarter, hour, day, older, unknown }

/// How a node is reached.
enum ReachGroup { direct, one, two, more, none }

/// A node with its distance and the compass point it lies towards, 0 north
/// clockwise to 7 north west.
typedef PlacedNode = ({RememberedNode node, double metres, int point});

/// A repeater heard without any hops, and how well.
typedef DirectRepeater = ({RememberedNode node, double snr, DateTime at});

/// Everything the field statistics page shows.
final class FieldStats {
  const FieldStats({
    required this.nodes,
    required this.heard,
    required this.bars,
    required this.kinds,
    required this.reach,
    required this.nearest,
    required this.farthest,
    required this.quietFavourites,
  });

  /// The nodes heard within the chosen time.
  final List<RememberedNode> nodes;

  /// Every remembered node by how long ago it was heard, whatever time is
  /// chosen.
  final Map<HeardGroup, List<RememberedNode>> heard;

  /// The nodes by when they were last heard, the oldest bar first. Each
  /// node is in one bar at most.
  final List<List<RememberedNode>> bars;

  /// [nodes] by kind. Kinds the app doesn't know are together under
  /// [NodeType.unknown].
  final Map<NodeType, List<RememberedNode>> kinds;
  final Map<ReachGroup, List<RememberedNode>> reach;

  /// All of them when five or fewer have a position, else the nearest three
  /// and the farthest two. Null without a position to measure from.
  final List<PlacedNode>? nearest;
  final List<PlacedNode> farthest;

  /// Favourites not heard for a day.
  final List<RememberedNode> quietFavourites;
}

HeardGroup heardGroup(DateTime? at, DateTime now) {
  if (at == null) return HeardGroup.unknown;
  final age = now.difference(at);
  if (age <= const Duration(minutes: 15)) return HeardGroup.quarter;
  if (age <= const Duration(hours: 1)) return HeardGroup.hour;
  if (age <= const Duration(hours: 24)) return HeardGroup.day;
  return HeardGroup.older;
}

ReachGroup reachGroup(int? hops) => switch (hops) {
  null => ReachGroup.none,
  0 => ReachGroup.direct,
  1 => ReachGroup.one,
  2 => ReachGroup.two,
  _ => ReachGroup.more,
};

/// Works out the figures for [all] nodes as of [now], measuring from [here].
FieldStats fieldStats(
  List<RememberedNode> all, {
  required DateTime now,
  required FieldRange range,
  LatLng? here,
}) {
  final span = range.span;
  final nodes = [
    for (final n in all)
      if (span == null ||
          (n.heardAt != null && !n.heardAt!.isBefore(now.subtract(span))))
        n,
  ];
  int newestFirst(RememberedNode a, RememberedNode b) {
    final (x, y) = (a.heardAt, b.heardAt);
    if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
    return y.compareTo(x);
  }

  nodes.sort(newestFirst);
  final heard = {for (final g in HeardGroup.values) g: <RememberedNode>[]};
  for (final n in [...all]..sort(newestFirst)) {
    heard[heardGroup(n.heardAt, now)]!.add(n);
  }

  final bars = [for (var i = 0; i < range.bars; i++) <RememberedNode>[]];
  for (final n in nodes) {
    final at = n.heardAt;
    if (at == null) continue;
    final back = now.difference(at).inMicroseconds ~/ range.bar.inMicroseconds;
    // Right on the far edge still belongs to the last bar.
    final i = back == range.bars && span != null ? back - 1 : back;
    if (i >= 0 && i < range.bars) bars[range.bars - 1 - i].add(n);
  }

  final kinds = <NodeType, List<RememberedNode>>{
    for (final t in const [
      NodeType.chat,
      NodeType.repeater,
      NodeType.room,
      NodeType.sensor,
      NodeType.unknown,
    ])
      t: [],
  };
  final reach = {for (final g in ReachGroup.values) g: <RememberedNode>[]};
  for (final n in nodes) {
    (kinds[n.type] ?? kinds[NodeType.unknown]!).add(n);
    reach[reachGroup(n.hops)]!.add(n);
  }

  List<PlacedNode>? nearest;
  var farthest = const <PlacedNode>[];
  if (here != null) {
    final placed = <PlacedNode>[
      for (final n in nodes)
        if (n.position case final at?)
          (
            node: n,
            metres: metresBetween(here, at),
            point: compassPointIndex(bearingDegrees(here, at)),
          ),
    ]..sort((a, b) => a.metres.compareTo(b.metres));
    if (placed.length <= 5) {
      nearest = placed;
    } else {
      nearest = placed.sublist(0, 3);
      farthest = placed.sublist(placed.length - 2);
    }
  }

  return FieldStats(
    nodes: nodes,
    heard: heard,
    bars: bars,
    kinds: kinds,
    reach: reach,
    nearest: nearest,
    farthest: farthest,
    quietFavourites: [
      for (final n in all)
        if (n.favourite &&
            (n.heardAt == null ||
                now.difference(n.heardAt!) > const Duration(hours: 24)))
          n,
    ],
  );
}

/// How long a repeater heard directly stays on the list.
const directRepeaterFor = Duration(minutes: 30);

/// The best [count] of [heard]: the strongest first, the newest breaking
/// ties, none from longer ago than [directRepeaterFor].
List<DirectRepeater> bestDirect(
  Iterable<DirectRepeater> heard,
  DateTime now, {
  int count = 5,
}) {
  final fresh =
      [
        for (final r in heard)
          if (now.difference(r.at) <= directRepeaterFor) r,
      ]..sort((a, b) {
        final snr = b.snr.compareTo(a.snr);
        return snr != 0 ? snr : b.at.compareTo(a.at);
      });
  return fresh.take(count).toList();
}

/// The repeaters [radioKey] heard without a hop lately, each at its newest
/// hearing, best first. Watch again to see the old ones drop out.
final directRepeatersProvider = FutureProvider.autoDispose
    .family<List<DirectRepeater>, String>((ref, radioKey) async {
      final nodes = {
        for (final n in ref.watch(rememberedNodesProvider(radioKey)))
          if (n.type == NodeType.repeater) n.publicKey: n,
      };
      // Under the cover there are no nodes, so nothing is looked up.
      if (nodes.isEmpty) return const [];
      final now = ref.watch(safetyClockProvider)();
      final sightings = await sightingsSince(
        ref.watch(databaseProvider),
        radioKey,
        now.subtract(directRepeaterFor),
      );
      return bestDirect([
        for (final MapEntry(:key, :value) in sightings.entries)
          if (nodes[key] case final node?)
            for (final s
                in value.reversed
                    .where((s) => s.hops == 0 && s.snr != null)
                    .take(1))
              (
                node: node,
                snr: s.snr!,
                at: DateTime.fromMillisecondsSinceEpoch(s.at),
              ),
      ], now);
    });

/// The repeaters whose battery is low or going down fast, by what battery
/// watch knows of each one's battery, the emptiest first.
final weakBatteriesProvider = Provider.autoDispose
    .family<List<BatteryRow>, String>(
      (ref, radioKey) =>
          [
            for (final row
                in ref.watch(batteryRowsProvider(radioKey)) ??
                    const <BatteryRow>[])
              if (row.summary.status == BatteryStatus.low ||
                  row.summary.status == BatteryStatus.fallingFast)
                row,
          ]..sort(
            (a, b) =>
                (a.summary.percent ?? 100).compareTo(b.summary.percent ?? 100),
          ),
    );

/// [stats] as a CSV file, one line for each node in the chosen time.
/// Distances are from [here]; positions themselves are left out.
String fieldStatsCsv(FieldStats stats, {LatLng? here}) {
  final out = StringBuffer(
    'name,type,public_key,last_heard,hops,distance_m,favourite\r\n',
  );
  for (final n in stats.nodes) {
    final away = here == null || n.position == null
        ? ''
        : metresBetween(here, n.position!).toStringAsFixed(0);
    out.write(
      '${csvCell(n.name)},${n.type.name},${csvCell(n.publicKey)},'
      '${n.heardAt?.toUtc().toIso8601String() ?? ''},${n.hops ?? ''},$away,'
      '${n.favourite ? 'yes' : 'no'}\r\n',
    );
  }
  return out.toString();
}

/// Saves a statistics file. Gives whether it was saved. Tests replace this.
final statsFileSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              await FilePicker.saveFile(fileName: name, bytes: bytes) != null,
    );
