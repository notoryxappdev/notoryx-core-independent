/// The order of the Nodes tab, and when each contact was last heard.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'contact_room.dart';
import 'stale_nodes.dart';
import 'text_folding.dart';

/// Setting key; the chosen [NodeSort]'s name.
const nodeSortKey = 'view.nodeSort';

/// What the Nodes tab can be sorted by.
enum NodeSort {
  name,
  heard,
  hops;

  String label(AppLocalizations l10n) => switch (this) {
    name => l10n.name,
    heard => l10n.sortByHeard,
    hops => l10n.sortByHops,
  };
}

/// The order in use. Shared by every radio, like the other ways of looking
/// at the list.
final nodeSortProvider = StreamProvider<NodeSort>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(nodeSortKey)
      .map((m) => NodeSort.values.asNameMap()[m['']] ?? NodeSort.name),
);

Future<void> setNodeSort(MeshStore store, NodeSort sort) =>
    store.saveSetting(nodeSortKey, sort.name);

/// When this phone last heard each node through a radio, by public key.
final heardTimesProvider = StreamProvider.family<Map<String, DateTime>, String>(
  (ref, radioKey) => ref.watch(storeProvider).watchHeardTimes(radioKey),
);

/// When [contact] was last heard, or null when that isn't known. [byPhone]
/// is when this phone heard them; without it only the time they put in
/// their own advert is left, which counts if it could be true.
DateTime? contactHeard(Contact contact, DateTime? byPhone, DateTime now) {
  final advert = plausibleHeard(advertTime(contact.lastAdvert), now);
  final phone = plausibleHeard(byPhone, now);
  if (phone == null || advert == null) return phone ?? advert;
  // The radio goes on hearing them while this phone is away. A later advert
  // counts only as far as the radio's own clock bears it out.
  final radio = plausibleHeard(advertTime(contact.lastModified), now) ?? phone;
  final since = advert.isBefore(radio) ? advert : radio;
  return since.isAfter(phone) ? since : phone;
}

/// [contacts] in order of [sort]: favourites first, then the rest, and last
/// in each part those it isn't known for. Equals go by name.
List<Contact> sortContacts(
  Iterable<Contact> contacts,
  NodeSort sort, {
  required DateTime? Function(Contact contact) heard,
}) {
  final rows = [
    for (final c in contacts)
      (
        contact: c,
        favourite: isFavourite(c),
        name: foldText(c.name),
        // Smaller comes first.
        rank: switch (sort) {
          NodeSort.name => 0,
          NodeSort.heard => switch (heard(c)) {
            final time? => -time.millisecondsSinceEpoch,
            null => null,
          },
          NodeSort.hops =>
            c.outPathLength == pathUnknown ? null : c.outPathLength & 0x3F,
        },
      ),
  ];
  rows.sort((a, b) {
    if (a.favourite != b.favourite) return a.favourite ? -1 : 1;
    final byRank = switch ((a.rank, b.rank)) {
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
      (final x?, final y?) => x.compareTo(y),
    };
    if (byRank != 0) return byRank;
    final byName = a.name.compareTo(b.name);
    if (byName != 0) return byName;
    return a.contact.publicKey.compareTo(b.contact.publicKey);
  });
  return [for (final row in rows) row.contact];
}
