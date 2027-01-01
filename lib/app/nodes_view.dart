/// How the Nodes tab is being looked at, and the parts its list falls into
/// when it's sorted by last heard.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'contact_room.dart' show isFavourite;
import 'cover_mode.dart';

/// The kinds of node the list can be narrowed to.
enum NodeFilter {
  all,
  people,
  repeaters,
  rooms,
  sensors;

  bool passes(int type) => switch (this) {
    all => true,
    people => NodeType.fromByte(type) == NodeType.chat,
    repeaters => NodeType.fromByte(type) == NodeType.repeater,
    rooms => NodeType.fromByte(type) == NodeType.room,
    sensors => NodeType.fromByte(type) == NodeType.sensor,
  };

  String label(AppLocalizations l10n) => switch (this) {
    all => l10n.filterAll,
    people => l10n.filterPeople,
    repeaters => l10n.filterRepeaters,
    rooms => l10n.filterRooms,
    sensors => l10n.filterSensors,
  };
}

final _hexOnly = RegExp(r'^[0-9a-f]{2,}$');

/// Whether a node is what was typed in the search: part of its name, or the
/// start of its public key.
bool nodeMatches(String search, {required String name, required String key}) {
  final wanted = search.trim().toLowerCase();
  return name.toLowerCase().contains(wanted) ||
      (_hexOnly.hasMatch(wanted) && key.toLowerCase().startsWith(wanted));
}

/// A part of the list when it's sorted by last heard.
enum HeardPart {
  favourites,
  hour,
  day,
  week,
  older,
  unknown;

  String label(AppLocalizations l10n) => switch (this) {
    favourites => l10n.uindFavourites,
    hour => l10n.gmapHeardHour,
    day => l10n.gmapHeardDay,
    week => l10n.gmapHeardWeek,
    older => l10n.uindOlder,
    unknown => l10n.statHeardUnknown,
  };
}

/// The part [contact] belongs to when it was last heard at [heard].
HeardPart heardPart(Contact contact, DateTime? heard, DateTime now) {
  if (isFavourite(contact)) return HeardPart.favourites;
  if (heard == null) return HeardPart.unknown;
  final ago = now.difference(heard);
  if (ago < const Duration(hours: 1)) return HeardPart.hour;
  if (ago < const Duration(days: 1)) return HeardPart.day;
  if (ago < const Duration(days: 7)) return HeardPart.week;
  return HeardPart.older;
}

/// What the list is narrowed to, and which parts are folded away.
typedef NodesView = ({
  NodeFilter filter,

  /// The id of the group shown instead of a kind of node.
  String? group,
  String search,
  Set<HeardPart> folded,
});

/// How each radio's list is being looked at, by the radio's key. Kept while
/// the app runs, so a visit to another tab doesn't clear it.
final nodesViewProvider =
    NotifierProvider.family<NodesViewNotifier, NodesView, String>(
      (_) => NodesViewNotifier(),
    );

class NodesViewNotifier extends Notifier<NodesView> {
  @override
  NodesView build() {
    // A name typed before the cover went up must not show under it.
    ref.watch(coverModeProvider);
    return (filter: NodeFilter.all, group: null, search: '', folded: const {});
  }

  /// Shows one kind of node, or the group [group]. They are one choice.
  void show(NodeFilter filter, {String? group}) => state = (
    filter: filter,
    group: group,
    search: state.search,
    folded: state.folded,
  );

  void search(String text) => state = (
    filter: state.filter,
    group: state.group,
    search: text,
    folded: state.folded,
  );

  /// Folds a part of the list away, or opens it again.
  void fold(HeardPart part) => state = (
    filter: state.filter,
    group: state.group,
    search: state.search,
    folded: state.folded.contains(part)
        ? state.folded.difference({part})
        : {...state.folded, part},
  );

  /// Every kind of node again, and nothing searched for.
  void showAll() => state = (
    filter: NodeFilter.all,
    group: null,
    search: '',
    folded: state.folded,
  );
}
