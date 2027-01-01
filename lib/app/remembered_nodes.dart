/// Every node the app remembers for a radio, once each: the radio's
/// contacts, the ones only heard nearby, and the ones in the journal.
library;

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'contact_room.dart' show isFavourite;
import 'node_journal.dart';
import 'safety.dart' show safetyClockProvider;
import 'stale_nodes.dart';

/// What is known about one node, whichever list it came from.
final class RememberedNode {
  const RememberedNode({
    required this.publicKey,
    required this.name,
    required this.type,
    this.heardAt,
    this.position,
    this.hops,
    this.isContact = false,
    this.favourite = false,
    this.lastAdvert = 0,
    this.outPathLength,
  });

  /// Hex, in small letters.
  final String publicKey;
  final String name;
  final NodeType type;

  /// When it was last heard, by this device's clock where that is known.
  /// Null when never, or when only a wrong clock says so.
  final DateTime? heardAt;
  final LatLng? position;

  /// Hops on the radio's route to it, 0 for heard directly. Null when the
  /// radio has no route.
  final int? hops;
  final bool isContact;
  final bool favourite;

  /// Its own clock's time of its last advert, in Unix seconds.
  final int lastAdvert;

  /// The radio's encoded route length, for a contact.
  final int? outPathLength;
}

LatLng? _place(double? latitude, double? longitude) =>
    latitude == null ||
        longitude == null ||
        (latitude == 0 && longitude == 0) ||
        latitude.abs() > 90 ||
        longitude.abs() > 180
    ? null
    : LatLng(latitude, longitude);

/// Puts the three lists together. A contact's own details win, then the
/// newest hearing, and the time is the latest any of them has. [places]
/// holds the last position the journal knows, by key.
List<RememberedNode> mergeNodes({
  required Iterable<Contact> contacts,
  required Iterable<DiscoveredData> discovered,
  required Iterable<JournalNode> journal,
  required DateTime now,
  Map<String, LatLng> places = const {},
}) {
  final heard = <String, DateTime>{};
  void note(String key, DateTime? at) {
    final time = plausibleHeard(at, now);
    if (time == null) return;
    // A time a little ahead of the clock counts as now.
    final capped = time.isAfter(now) ? now : time;
    final before = heard[key];
    if (before == null || capped.isAfter(before)) heard[key] = capped;
  }

  for (final j in journal) {
    note(
      j.nodeKey.toLowerCase(),
      DateTime.fromMillisecondsSinceEpoch(j.lastHeard),
    );
  }
  for (final d in discovered) {
    note(
      d.publicKey.toLowerCase(),
      DateTime.fromMillisecondsSinceEpoch(d.heardAt),
    );
  }
  for (final c in contacts) {
    // The node's own clock, so only when nothing better is known.
    final key = c.publicKey.toLowerCase();
    if (!heard.containsKey(key)) note(key, advertTime(c.lastAdvert));
  }

  final out = <String, RememberedNode>{};
  for (final c in contacts) {
    final key = c.publicKey.toLowerCase();
    final route = c.outPathLength;
    out[key] = RememberedNode(
      publicKey: key,
      name: c.name,
      type: NodeType.fromByte(c.type),
      heardAt: heard[key],
      position: _place(c.latitude, c.longitude) ?? places[key],
      hops: route == pathUnknown ? null : route & 0x3F,
      isContact: true,
      favourite: isFavourite(c),
      lastAdvert: c.lastAdvert,
      outPathLength: route,
    );
  }
  for (final d in discovered) {
    final key = d.publicKey.toLowerCase();
    out.putIfAbsent(
      key,
      () => RememberedNode(
        publicKey: key,
        name: d.name,
        type: NodeType.fromByte(d.type),
        heardAt: heard[key],
        position: _place(d.latitude, d.longitude) ?? places[key],
        lastAdvert: d.lastAdvert,
      ),
    );
  }
  for (final j in journal) {
    final key = j.nodeKey.toLowerCase();
    out.putIfAbsent(
      key,
      () => RememberedNode(
        publicKey: key,
        name: j.name,
        type: NodeType.fromByte(j.type),
        heardAt: heard[key],
        position: places[key],
        lastAdvert: j.lastHeard ~/ 1000,
      ),
    );
  }
  return [...out.values];
}

/// The last position each node in the journal gave.
final _journalPlacesProvider = StreamProvider.autoDispose
    .family<Map<String, LatLng>, String>((ref, radioKey) async* {
      // This starts a moment later, and by then it may not be wanted.
      if (!ref.mounted) return;
      final db = ref.watch(databaseProvider);
      // Empty while the cover is up, because the journal is.
      await ref.watch(journalNodesProvider(radioKey).future);
      if (!ref.mounted) return;
      if (ref.read(journalNodesProvider(radioKey)).value?.isEmpty ?? true) {
        yield const {};
        return;
      }
      final rows = await db
          .customSelect(
            'SELECT node_key, latitude, longitude, MAX(at) FROM journal_sightings '
            'WHERE radio_key = ? AND latitude IS NOT NULL '
            'AND longitude IS NOT NULL GROUP BY node_key',
            variables: [Variable(radioKey)],
          )
          .get();
      yield {
        for (final row in rows)
          row.read<String>('node_key'): ?_place(
            row.read<double>('latitude'),
            row.read<double>('longitude'),
          ),
      };
    });

/// [mergeNodes] for a radio, kept up to date. Empty while the cover is up,
/// as its sources are.
final rememberedNodesProvider = Provider.autoDispose
    .family<List<RememberedNode>, String>(
      (ref, radioKey) => mergeNodes(
        contacts: ref.watch(contactsProvider(radioKey)).value ?? const [],
        discovered: ref.watch(discoveredProvider(radioKey)).value ?? const [],
        journal: ref.watch(journalNodesProvider(radioKey)).value ?? const [],
        places: ref.watch(_journalPlacesProvider(radioKey)).value ?? const {},
        now: ref.watch(safetyClockProvider)(),
      ),
    );
