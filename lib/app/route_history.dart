/// What this phone remembers about routes: how well each link was measured,
/// and how often messages got through on each route.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'route_planner.dart';
import 'safety.dart';

/// How long a measured link counts.
const linkReadingLife = Duration(days: 30);

/// The most links and routes remembered for one radio.
const maxLinkReadings = 500;
const maxRouteRecords = 300;

const _setting = 'route_history:';

/// How well a link worked when it was last measured, in dB, the weaker of
/// the two directions.
typedef LinkReading = ({double snr, DateTime at});

/// How a route did: messages tried on it, how many were confirmed, and when
/// it last worked.
typedef RouteRecord = ({int tries, int worked, DateTime? lastWorked});

/// The key of a link between two nodes, in either direction. This radio is
/// the empty ID.
String linkKey(String a, String b) => a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';

/// The key of the route [hops] to the node with key [contact].
String routeKey(String contact, List<String> hops, int hashBytes) =>
    '${contact.substring(0, math.min(16, contact.length)).toLowerCase()}'
    '|$hashBytes|${hops.join('>').toLowerCase()}';

/// The key flooding to [contact] is counted under.
String floodKey(String contact) =>
    '${contact.substring(0, math.min(16, contact.length)).toLowerCase()}|flood';

/// Everything remembered for one radio.
final class RouteHistory {
  const RouteHistory({this.links = const {}, this.routes = const {}});

  final Map<String, LinkReading> links;
  final Map<String, RouteRecord> routes;

  /// The reading for link [key], unless it's too old at [now].
  LinkReading? link(String key, DateTime now) => switch (links[key]) {
    final r? when now.difference(r.at) <= linkReadingLife => r,
    _ => null,
  };

  RouteHistory withLinks(Map<String, double> measured, DateTime now) {
    final all = {
      for (final MapEntry(:key, :value) in links.entries)
        if (!measured.containsKey(key) &&
            now.difference(value.at) <= linkReadingLife)
          key: value,
      for (final MapEntry(:key, :value) in measured.entries)
        key: (snr: value, at: now),
    };
    while (all.length > maxLinkReadings) {
      all.remove(all.keys.first);
    }
    return RouteHistory(links: all, routes: routes);
  }

  /// One more message tried on route [key].
  RouteHistory withTry(
    String key, {
    required bool worked,
    required DateTime now,
  }) {
    final old = routes[key];
    final all = {...routes}..remove(key);
    // Older results fade, so a route that got better or worse shows it.
    final fade = (old?.tries ?? 0) >= 20;
    final tries = fade ? old!.tries ~/ 2 : old?.tries ?? 0;
    final before = fade ? old!.worked ~/ 2 : old?.worked ?? 0;
    all[key] = (
      tries: tries + 1,
      worked: before + (worked ? 1 : 0),
      lastWorked: worked ? now : old?.lastWorked,
    );
    while (all.length > maxRouteRecords) {
      all.remove(all.keys.first);
    }
    return RouteHistory(links: links, routes: all);
  }

  String encode() => jsonEncode({
    'links': {
      for (final MapEntry(:key, :value) in links.entries)
        key: [value.snr, value.at.millisecondsSinceEpoch],
    },
    'routes': {
      for (final MapEntry(:key, :value) in routes.entries)
        key: [
          value.tries,
          value.worked,
          value.lastWorked?.millisecondsSinceEpoch,
        ],
    },
  });

  static RouteHistory decode(String? raw) {
    if (raw == null) return const RouteHistory();
    Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return const RouteHistory();
    }
    if (json is! Map<String, Object?>) return const RouteHistory();
    DateTime time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
    return RouteHistory(
      links: {
        if (json['links'] case final Map<String, Object?> links)
          for (final MapEntry(:key, :value) in links.entries)
            if (value case [final num snr, final int at])
              key: (snr: snr.toDouble(), at: time(at)),
      },
      routes: {
        if (json['routes'] case final Map<String, Object?> routes)
          for (final MapEntry(:key, :value) in routes.entries)
            if (value case [final int tries, final int worked, final int? last])
              key: (
                tries: tries,
                worked: worked,
                lastWorked: last == null ? null : time(last),
              ),
      },
    );
  }
}

/// The links a [trace] along [contact]'s route measured, by [linkKey].
Map<String, double> measuredLinks(Contact contact, TraceData trace) {
  final hops = routeHops(contact);
  if (hops == null) return const {};
  final chain = ['', ...hops, nodeHash(contact, routeHashBytes(contact))];
  final legs = routeLegs(contact, you: '', name: (h) => h, trace: trace);
  return {
    for (final (i, leg) in legs.indexed)
      linkKey(chain[i], chain[i + 1]): ?weakerSnr(leg.out, leg.back),
  };
}

final routeHistoryProvider = StreamProvider.family<RouteHistory, String>(
  (ref, radioKey) => uncovered(
    ref,
    const RouteHistory(),
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix('$_setting$radioKey')
        .map((s) => RouteHistory.decode(s[''])),
  ),
);

/// What is remembered for [radioKey] now.
Future<RouteHistory> readRouteHistory(MeshStore store, String radioKey) async =>
    RouteHistory.decode(await store.setting('$_setting$radioKey'));

/// Changes what is remembered for [radioKey].
Future<void> changeRouteHistory(
  MeshStore store,
  String radioKey,
  RouteHistory Function(RouteHistory now) change,
) => store.changeSetting(
  '$_setting$radioKey',
  (raw) => change(RouteHistory.decode(raw)).encode(),
);

/// Works out which route each direct message was tried on and whether it got
/// through. Feed it the messages and the contacts as they change.
final class DeliveryCounter {
  final _routes = <int, ({List<String>? hops, int size, int tries})>{};
  final _done = <int>{};

  /// The results that became known, by route key.
  List<({String key, bool worked})> take(
    List<Message> messages,
    Map<String, Contact> contacts,
  ) {
    final out = <({String key, bool worked})>[];
    for (final m in messages) {
      if (m.kind != MessageKind.direct || !m.outgoing || _done.contains(m.id)) {
        continue;
      }
      final to = m.thread.substring(2);
      final contact = contacts[to];
      final over =
          m.status == MessageStatus.delivered ||
          m.status == MessageStatus.failed;
      if (!over) {
        // The route may have changed by the time the answer comes, so note
        // the one in use as the message leaves.
        if (contact != null && m.attempts > 0) {
          // One that flooded never was on the contact's route.
          final hops = m.flooded == true && !_routes.containsKey(m.id)
              ? null
              : routeHops(contact);
          final size = routeHashBytes(contact);
          final before = _routes[m.id];
          if (before == null) {
            _routes[m.id] = (hops: hops, size: size, tries: m.attempts);
          } else if (before.hops case final old?
              when hops != null &&
                  m.flooded != true &&
                  m.attempts > before.tries &&
                  routeKey(to, old, before.size) != routeKey(to, hops, size)) {
            // A later try took another route, so the first one failed.
            out.add((key: routeKey(to, old, before.size), worked: false));
            _routes[m.id] = (hops: hops, size: size, tries: m.attempts);
          }
        }
        continue;
      }
      _done.add(m.id);
      final route = _routes.remove(m.id);
      if (route == null || m.attempts == 0) continue;
      final worked = m.status == MessageStatus.delivered;
      final flooded = m.flooded == true;
      if (route.hops case final hops?) {
        // A last try that flooded means the route itself had failed.
        out.add((
          key: routeKey(to, hops, route.size),
          worked: worked && !flooded,
        ));
      }
      if (flooded) out.add((key: floodKey(to), worked: worked));
    }
    return out;
  }
}

/// Counts deliveries while a radio is connected.
final routeHistoryRecorderProvider = Provider<void>((ref) {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) return;
  final store = ref.read(storeProvider);
  final clock = ref.read(safetyClockProvider);
  final log = ref.read(connectionLogProvider);
  final key = state.radio.key;
  final counter = DeliveryCounter();
  var contacts = const <String, Contact>{};
  final people = store.watchContacts(key).listen((list) {
    contacts = {for (final c in list) c.publicKey: c};
  });
  final messages = store
      .watchOutgoingDirectSince(key, clock().millisecondsSinceEpoch)
      .listen((list) async {
        final results = counter.take(list, contacts);
        if (results.isEmpty) return;
        try {
          await changeRouteHistory(store, key, (now) {
            var next = now;
            for (final r in results) {
              next = next.withTry(r.key, worked: r.worked, now: clock());
            }
            return next;
          });
        } on Object catch (e) {
          log.add('route history: $e');
        }
      });
  ref.onDispose(() {
    unawaited(people.cancel());
    unawaited(messages.cancel());
  });
});
