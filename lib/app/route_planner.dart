/// Route view and route picker: the hops on the way to a contact with how
/// well each link works, and other ways through the mesh worth trying.
///
/// Link quality comes from two places this app already records: a trace
/// along the route (signal-to-noise for each hop, both ways) and the paths
/// heard on flooded packets (which repeaters pass packets to which, how
/// often, and how well this radio hears the last one).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../data/data.dart';
import '../radio/radio.dart';
import 'path_graph.dart';
import 'route_history.dart';
import 'signal_scale.dart';

/// How usable a link is, from its signal-to-noise ratio in dB. See
/// [SignalGrade].
enum LinkQuality {
  good,
  fair,
  poor,
  unknown;

  static LinkQuality fromSnr(double? snr) => snr == null
      ? unknown
      : switch (SignalGrade.of(snr)) {
          SignalGrade.good => good,
          SignalGrade.fair => fair,
          SignalGrade.poor => poor,
        };

  /// The worse of two, ignoring unknowns.
  LinkQuality worse(LinkQuality other) {
    if (this == unknown) return other;
    if (other == unknown) return this;
    return index > other.index ? this : other;
  }
}

/// The hop hashes, in hex, of [contact]'s stored route: nearest repeater
/// first. Null when the radio has no route and will flood.
List<String>? routeHops(Contact contact) {
  if (contact.outPathLength == pathUnknown) return null;
  final count = contact.outPathLength & 0x3F;
  final size = routeHashBytes(contact);
  if (contact.outPath.length < count * size) return null;
  return splitHops(contact.outPath.sublist(0, count * size), size);
}

/// The hops of [path], each [size] bytes long, in hex.
List<String> splitHops(List<int> path, int size) => [
  for (var i = 0; i + size <= path.length; i += size)
    toHex(path.sublist(i, i + size)),
];

/// The hash size of [contact]'s route. When it has none, [radioDefault]:
/// the size the radio reports using, 1 on firmware that doesn't report it.
int routeHashBytes(Contact contact, {int? radioDefault}) =>
    contact.outPathLength == pathUnknown
    ? radioDefault ?? 1
    : (contact.outPathLength >> 6) + 1;

/// Most repeaters a stored route holds at [hashBytes] each. The hop count
/// has six bits, and all the hashes together fit in [maxPathSize].
int maxRouteHops(int hashBytes) => math.min(63, maxPathSize ~/ hashBytes);

/// [contact]'s own hash at [hashBytes], as repeaters list it on paths.
String nodeHash(Contact contact, int hashBytes) =>
    contact.publicKey.substring(0, hashBytes * 2).toLowerCase();

bool _passesTraces(Contact c) {
  final type = NodeType.fromByte(c.type);
  return type == NodeType.repeater || type == NodeType.room;
}

/// One link on a route, between two neighbouring nodes. [out] is how well
/// [to] heard [from]; [back] is how well [from] heard [to] on the way
/// back. Either is null when it hasn't been measured.
typedef RouteLeg = ({String from, String to, double? out, double? back});

/// The weaker of two measured signals, or null when there are none.
double? weakerSnr(double? a, double? b) => switch ((a, b)) {
  (final x?, final y?) => math.min(x, y),
  _ => a ?? b,
};

extension RouteLegQuality on RouteLeg {
  LinkQuality get quality =>
      LinkQuality.fromSnr(out).worse(LinkQuality.fromSnr(back));
}

/// The legs of the route to [contact], named with [name] (which gets a hop
/// hash and returns a display name). [you] names this radio. With a
/// [trace] taken along the route by the trace planner, each leg carries the
/// measured signal both ways.
List<RouteLeg> routeLegs(
  Contact contact, {
  required String you,
  required String Function(String hash) name,
  TraceData? trace,
}) {
  final hops = routeHops(contact) ?? const <String>[];
  final nodes = [you, for (final h in hops) name(h), contact.name];
  final legCount = nodes.length - 1;
  // A trace goes out through every hop (and the contact, when it passes
  // traces on) and back the same way. Its signal list is: each node on the
  // way out hearing the one before, then each on the way back, then this
  // radio hearing the first hop.
  final traced = _passesTraces(contact) ? legCount : legCount - 1;
  final snrs = trace == null ? null : [...trace.snrs, trace.finalSnr];
  final fits = snrs != null && traced > 0 && snrs.length == 2 * traced;
  double? out(int leg) => fits && leg < traced ? snrs[leg] : null;
  double? back(int leg) {
    if (!fits || leg >= traced) return null;
    // Leg 0's back signal is the last one; leg k's is 2·traced − 1 − k.
    return snrs[2 * traced - 1 - leg];
  }

  return [
    for (var i = 0; i < legCount; i++)
      (from: nodes[i], to: nodes[i + 1], out: out(i), back: back(i)),
  ];
}

/// Where a route option came from.
enum RouteSource {
  /// The route the radio is using now.
  current,

  /// Built from paths heard on flooded packets.
  heard,

  /// No route: the message floods the whole mesh and the reply teaches the
  /// radio a new route.
  flood,
}

/// A way to reach a contact, rated for reliability.
typedef RouteOption = ({
  List<String> hops,
  int hashBytes,
  RouteSource source,

  /// 0 to 100: higher is more likely to get through.
  int score,

  /// The weakest link with a known quality.
  LinkQuality weakest,

  /// Links on the route that have been seen working (heard on a flooded
  /// packet or measured by a trace), out of [links].
  int seenLinks,
  int links,

  /// What the score is made of.
  RouteReasons reasons,
});

/// Why a route scores as it does. The points add up to the score.
typedef RouteReasons = ({
  /// Out of 40: how strong the weakest measured link is.
  int linkPoints,

  /// The weakest measured link in dB, or null when none was measured.
  double? weakestSnr,

  /// Links nobody measured, not counting the last one to a person's radio,
  /// which can't be.
  int unmeasured,

  /// Out of 30: how often messages got through this way.
  int deliveryPoints,
  int tries,
  int worked,

  /// Out of 20: fewer repeaters is better.
  int lengthPoints,

  /// Out of 10: whether it worked lately.
  int recencyPoints,
  DateTime? lastWorked,
});

/// What flooding counts as next to a route. It usually arrives, but costs
/// everyone airtime, so any fair route comes before it.
const _floodScore = 30;

/// A route is given up for flooding only after this many tries without one
/// that got through.
const _triesBeforeFlood = 3;

/// Rates and ranks the ways to reach [contact]: its current route, routes
/// built from [heard] paths, and flooding. Best first. [trace] is a trace
/// of the current route, if one was just taken, and [history] what this
/// phone remembers of routes.
///
/// Heard paths run from where a packet started to this radio, so reversed
/// they're a way out. They're used when they pass through [contact] itself
/// (a repeater or room) or through the repeater next to it on its current
/// route.
List<RouteOption> routeOptions(
  Contact contact,
  List<HeardPathRow> heard, {
  TraceData? trace,
  RouteHistory history = const RouteHistory(),
  DateTime? now,
}) {
  final time = now ?? DateTime.now();
  final current = routeHops(contact);
  final size = routeHashBytes(contact);
  final links = _linkEvidence(heard);
  final firstHop = {
    for (final r in directRepeaters(heard))
      if (r.averageSnr != null) r.hash.toLowerCase(): r.averageSnr!,
  };
  final measured = current == null
      ? const <RouteLeg>[]
      : routeLegs(contact, you: '', name: (h) => h, trace: trace);

  final candidates = <String, (List<String>, int, RouteSource)>{};
  final heardAt = <String, int>{};
  void add(
    List<String> hops,
    int hashBytes,
    RouteSource source, [
    int lastAt = 0,
  ]) {
    final key = '$hashBytes:${pathKey(hops)}';
    candidates.putIfAbsent(key, () => (hops, hashBytes, source));
    heardAt[key] = math.max(lastAt, heardAt[key] ?? 0);
  }

  if (current != null) add(current, size, RouteSource.current);

  final sizes = current == null ? {1, 2, 3} : {size};
  for (final p in heard) {
    if (!sizes.contains(p.hashBytes)) continue;
    final hops = [for (final h in pathHops(p.hops)) h.toLowerCase()];
    // Through the contact itself: the repeaters after it lead here.
    if (_passesTraces(contact)) {
      final at = hops.indexOf(nodeHash(contact, p.hashBytes));
      if (at >= 0) {
        add(
          hops.sublist(at + 1).reversed.toList(),
          p.hashBytes,
          RouteSource.heard,
          p.lastAt,
        );
      }
    }
    // Through the repeater next to the contact on its current route.
    if (current != null && current.isNotEmpty) {
      final anchor = current.last.toLowerCase();
      final at = hops.indexOf(anchor);
      if (at >= 0) {
        add(
          [...hops.sublist(at + 1).reversed, anchor],
          p.hashBytes,
          RouteSource.heard,
          p.lastAt,
        );
      }
    }
  }

  final floodRecord = history.routes[floodKey(contact.publicKey)];
  final options = <RouteOption>[
    for (final MapEntry(:key, value: (hops, hashBytes, source))
        in candidates.entries)
      _rate(
        hops,
        hashBytes,
        source,
        links: links,
        firstHop: firstHop,
        measured: source == RouteSource.current ? measured : const [],
        target: _passesTraces(contact) ? nodeHash(contact, hashBytes) : null,
        history: history,
        record: history.routes[routeKey(contact.publicKey, hops, hashBytes)],
        heardAt: heardAt[key] ?? 0,
        now: time,
      ),
    (
      hops: const [],
      hashBytes: size,
      source: RouteSource.flood,
      score: _floodScore,
      weakest: LinkQuality.unknown,
      seenLinks: 0,
      links: 0,
      reasons: (
        linkPoints: 0,
        weakestSnr: null,
        unmeasured: 0,
        deliveryPoints: 0,
        tries: floodRecord?.tries ?? 0,
        worked: floodRecord?.worked ?? 0,
        lengthPoints: 0,
        recencyPoints: 0,
        lastWorked: floodRecord?.lastWorked,
      ),
    ),
  ];
  options.sort((a, b) {
    final s = b.score.compareTo(a.score);
    if (s != 0) return s;
    return a.source.index.compareTo(b.source.index);
  });
  return options;
}

/// The option worth switching to, or null when the current route (or
/// flooding, when there's no route) is already as good as anything else.
/// Flooding is only suggested when the route in use never gets through.
RouteOption? suggestedRoute(List<RouteOption> options) {
  if (options.isEmpty) return null;
  final flood = options.where((o) => o.source == RouteSource.flood).firstOrNull;
  final current = options
      .where((o) => o.source == RouteSource.current)
      .firstOrNull;
  final now = current ?? flood;
  if (now == null) return null;
  final best = options.where((o) => o.source != RouteSource.flood).firstOrNull;
  if (best != null && !identical(best, now) && best.score >= now.score + 10) {
    return best;
  }
  if (current != null &&
      current.reasons.worked == 0 &&
      current.reasons.tries >= _triesBeforeFlood) {
    return flood;
  }
  return null;
}

/// How often each link (from one hop to the next, both lowercase hex) was
/// seen on heard paths.
Map<String, int> _linkEvidence(List<HeardPathRow> heard) {
  final out = <String, int>{};
  for (final p in heard) {
    final hops = [for (final h in pathHops(p.hops)) h.toLowerCase()];
    for (var i = 0; i + 1 < hops.length; i++) {
      // Links work both ways often enough to count either direction.
      final key = linkKey(hops[i], hops[i + 1]);
      out[key] = (out[key] ?? 0) + p.count;
    }
  }
  return out;
}

/// Scores one route from 0 to 100: its links (40), deliveries (30), length
/// (20) and how lately it worked (10).
RouteOption _rate(
  List<String> hops,
  int hashBytes,
  RouteSource source, {
  required Map<String, int> links,
  required Map<String, double> firstHop,
  required List<RouteLeg> measured,
  required RouteHistory history,
  required RouteRecord? record,
  required int heardAt,
  required DateTime now,
  String? target,
}) {
  var weakest = LinkQuality.unknown;
  var seen = 0;
  double? weakestSnr;
  var unmeasured = 0;
  var measuredAt = 0;
  // The links this app can judge: you → first hop, then hop to hop, and on
  // to the contact when it's a repeater or room (a person's radio never
  // shows up on a repeater's path, so that last link can't be judged).
  final chain = [...hops, ?target];
  for (var i = 0; i < chain.length; i++) {
    final traced = i < measured.length ? measured[i] : null;
    final before = i == 0 ? '' : chain[i - 1];
    final kept = history.link(
      linkKey(before.toLowerCase(), chain[i].toLowerCase()),
      now,
    );
    final just = weakerSnr(traced?.out, traced?.back);
    final snr =
        just ?? kept?.snr ?? (i == 0 ? firstHop[chain[0].toLowerCase()] : null);
    if (just != null) measuredAt = now.millisecondsSinceEpoch;
    if (kept != null) {
      measuredAt = math.max(measuredAt, kept.at.millisecondsSinceEpoch);
    }
    final LinkQuality q;
    if (snr != null) {
      weakestSnr = weakerSnr(weakestSnr, snr);
      q = LinkQuality.fromSnr(snr);
    } else {
      unmeasured++;
      // Seen carrying packets, though nobody knows how well.
      q = switch (i == 0 ? 0 : links[linkKey(before, chain[i])] ?? 0) {
        0 => LinkQuality.unknown,
        1 => LinkQuality.fair,
        _ => LinkQuality.good,
      };
    }
    if (q != LinkQuality.unknown) seen++;
    weakest = weakest.worse(q);
  }
  final strength = weakestSnr == null
      ? 20
      : ((weakestSnr + 15) / 25 * 40).round().clamp(0, 40);
  final linkPoints = math.max(0, strength - 3 * unmeasured);
  final tries = record?.tries ?? 0;
  final worked = record?.worked ?? 0;
  final deliveryPoints = tries == 0 ? 15 : (30 * worked / tries).round();
  final lengthPoints = math.max(0, 20 - 3 * hops.length);
  final last = [
    heardAt,
    measuredAt,
    record?.lastWorked?.millisecondsSinceEpoch ?? 0,
  ].reduce(math.max);
  final lastWorked = last == 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(last);
  final recencyPoints = switch (lastWorked) {
    null => 0,
    final at when now.difference(at) <= const Duration(days: 1) => 10,
    final at when now.difference(at) <= const Duration(days: 7) => 5,
    _ => 0,
  };
  return (
    hops: hops,
    hashBytes: hashBytes,
    source: source,
    score: linkPoints + deliveryPoints + lengthPoints + recencyPoints,
    weakest: weakest,
    seenLinks: seen,
    links: chain.length,
    reasons: (
      linkPoints: linkPoints,
      weakestSnr: weakestSnr,
      unmeasured: unmeasured,
      deliveryPoints: deliveryPoints,
      tries: tries,
      worked: worked,
      lengthPoints: lengthPoints,
      recencyPoints: recencyPoints,
      lastWorked: lastWorked,
    ),
  );
}

/// Whether [hops] at [hashBytes] fits in a stored route.
bool routeFits(List<String> hops, int hashBytes) =>
    hashBytes >= 1 &&
    hashBytes <= 3 &&
    hops.length <= maxRouteHops(hashBytes) &&
    hops.every((h) => h.length == hashBytes * 2);

/// [hops] as the bytes of a stored route.
Uint8List routeBytes(List<String> hops) =>
    Uint8List.fromList([for (final h in hops) ...fromHex(h)]);

/// The encoded route length for [hopCount] hops of [hashBytes] each.
int encodeRouteLength(int hopCount, int hashBytes) =>
    ((hashBytes - 1) << 6) | hopCount;
