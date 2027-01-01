/// A word before a message is sent along a route that looks old or keeps
/// failing. Only for people the radio knows a route to, and only until the
/// person says to keep it.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'node_choices.dart';
import 'node_journal.dart';
import 'node_routes.dart';
import 'route_history.dart';
import 'route_planner.dart';
import 'safety.dart' show safetyClockProvider;
import 'stale_nodes.dart' show plausibleHeard;

/// Why a route is worth a word. The first that fits is the one shown.
enum RouteDoubt {
  /// Messages along it failed more often than they got through.
  failing,

  /// Nothing got through along it, and nothing came from the person, for
  /// [oldRouteAfter].
  old,
}

/// How long a route can go without a sign of life.
const oldRouteAfter = Duration(days: 3);

/// How many messages have to be tried before failures mean anything.
const _enoughTries = 2;

/// What is doubtful about [contact]'s stored route, or null for a route that
/// looks fine and for a contact without one. [heard] are the times there was
/// a sign of them, nulls where there was none.
///
/// A route nobody knows anything about, such as one that was just set, is
/// not doubted.
RouteDoubt? routeDoubt(
  Contact contact,
  RouteHistory history, {
  required Iterable<DateTime?> heard,
  required DateTime now,
}) {
  final hops = routeHops(contact);
  if (hops == null) return null;
  final record = history
      .routes[routeKey(contact.publicKey, hops, routeHashBytes(contact))];
  if (record != null &&
      record.tries >= _enoughTries &&
      record.tries - record.worked > record.worked) {
    return RouteDoubt.failing;
  }
  final signs = [
    for (final at in [
      ...heard,
      record?.lastWorked,
      // When the radio last changed the contact, its route included.
      DateTime.fromMillisecondsSinceEpoch(contact.lastModified * 1000),
    ])
      ?plausibleHeard(at, now),
  ];
  if (signs.isEmpty) return null;
  return signs.every((at) => now.difference(at) >= oldRouteAfter)
      ? RouteDoubt.old
      : null;
}

const _prefix = 'route_note:';

/// The most contacts an answer is kept for, on each radio.
const maxKeptRoutes = 500;

/// What "keep" stands for: this route, with this doubt about it.
String _mark(Contact contact, RouteDoubt doubt) =>
    '${doubt.name}|${routeHashBytes(contact)}|'
    '${routeHops(contact)?.join('>')}';

Map<String, String> _decode(String? raw) {
  if (raw == null) return const {};
  try {
    final json = jsonDecode(raw);
    return {
      if (json is Map<String, Object?>)
        for (final MapEntry(:key, :value) in json.entries)
          if (value is String) key: value,
    };
  } on FormatException {
    return const {};
  }
}

/// Says to keep [contact]'s route in spite of [doubt]. It isn't mentioned
/// again until the route or the reason is another one.
Future<void> keepDoubtfulRoute(
  MeshStore store,
  Contact contact,
  RouteDoubt doubt,
) => store.changeSetting('$_prefix${contact.radioKey}', (raw) {
  final all = {..._decode(raw)}..remove(contact.publicKey);
  all[contact.publicKey] = _mark(contact, doubt);
  while (all.length > maxKeptRoutes) {
    all.remove(all.keys.first);
  }
  return jsonEncode(all);
});

final _keptRoutesProvider = StreamProvider.family<Map<String, String>, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix('$_prefix$radioKey')
      .map((s) => _decode(s[''])),
);

/// What to say about the route to one contact before a message goes out, or
/// null for nothing.
final routeNoteProvider = FutureProvider.autoDispose
    .family<RouteDoubt?, ({String radioKey, String publicKey})>((
      ref,
      id,
    ) async {
      if (ref.watch(coverModeProvider)) return null;
      final contact = ref.watch(
        contactsProvider(id.radioKey).select(
          (all) =>
              all.value?.where((c) => c.publicKey == id.publicKey).firstOrNull,
        ),
      );
      if (contact == null || routeHops(contact) == null) return null;
      final ways = await ref.watch(nodeRoutesProvider(id.radioKey).future);
      // Someone who chose the way themselves needs no word about it.
      if (ways[id.publicKey]?.mode case RouteMode.flood || RouteMode.keep) {
        return null;
      }
      final history = await ref.watch(routeHistoryProvider(id.radioKey).future);
      final kept = await ref.watch(_keptRoutesProvider(id.radioKey).future);
      final wrote = await ref
          .watch(storeProvider)
          .lastIncomingAt(id.radioKey, Threads.direct(id.publicKey));
      final heard = await journalLastHeard(
        ref.watch(databaseProvider),
        id.radioKey,
        id.publicKey,
      );
      final doubt = routeDoubt(
        contact,
        history,
        heard: [
          wrote,
          heard,
          DateTime.fromMillisecondsSinceEpoch(contact.lastAdvert * 1000),
        ],
        now: ref.watch(safetyClockProvider)(),
      );
      if (doubt == null || kept[id.publicKey] == _mark(contact, doubt)) {
        return null;
      }
      return doubt;
    });
