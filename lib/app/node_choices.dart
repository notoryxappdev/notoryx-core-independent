/// What the person chose for single contacts, for screens to watch, and the
/// other route a message tries before it floods.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'node_region.dart';
import 'node_routes.dart';
import 'route_history.dart';
import 'route_planner.dart';

/// How messages to each contact of a radio travel, by public key. Contacts
/// left on automatic aren't in it.
final nodeRoutesProvider =
    StreamProvider.family<Map<String, NodeRoute>, String>(
      (ref, radioKey) => uncovered(
        ref,
        const {},
        () => ref
            .watch(storeProvider)
            .watchSettingsWithPrefix('$nodeRoutePrefix$radioKey')
            .map((s) => decodeNodeRoutes(s[''])),
      ),
    );

/// The region of each repeater and room of a radio that has one, by public
/// key.
final nodeRegionsProvider = StreamProvider.family<Map<String, String>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const {},
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix('$nodeRegionPrefix$radioKey')
        .map((s) => decodeNodeRegions(s[''])),
  ),
);

/// The best route to [contact] besides the one in use, going by what was
/// heard and what got through before. Null when none is better than a flood.
Future<({Uint8List path, int hashBytes})?> nextBestRoute(
  MeshDatabase db,
  Contact contact, {
  DateTime? now,
}) async {
  final heard = await (db.select(
    db.heardPaths,
  )..where((p) => p.radioKey.equals(contact.radioKey))).get();
  final history = await readRouteHistory(MeshStore(db), contact.radioKey);
  final options = routeOptions(contact, heard, history: history, now: now);
  for (final option in options) {
    // Best first, so nothing after the flood is worth a try.
    if (option.source == RouteSource.flood) return null;
    if (option.source == RouteSource.heard &&
        option.hops.isNotEmpty &&
        routeFits(option.hops, option.hashBytes)) {
      return (path: routeBytes(option.hops), hashBytes: option.hashBytes);
    }
  }
  return null;
}
