/// Named places that people share in chats, put together for the map, and
/// the positions in calls for help.
///
/// A place shared again by the same sender under the same name in the same
/// chat moves, and where it was before stays as a trail. On a channel a
/// sender's name proves nothing, so posts with different signatures never
/// move each other's places.
library;

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/protocol/emergency_text.dart';
import '../radio/radio.dart' show TextType;
import 'calls_for_help.dart';
import 'chat_mark.dart';
import 'collected.dart' show saysAllClear;
import 'connection.dart';
import 'cover_mode.dart';
import 'place_post.dart';
import 'safety.dart' show safetyClockProvider;
import 'shared_items.dart';

/// How long a shared place stays on the map.
const sharedPlacesKeep = Duration(days: 7);

/// The most places drawn at once; the newest stay.
const maxSharedPlaces = 200;

/// The most messages looked through for them.
const _maxPosts = 2000;

/// The most earlier spots kept of one place.
const maxPlaceTrail = 20;

/// The most places remembered as taken off the map, for one radio.
const maxPlacesGone = 500;

/// Setting key; '0' while the map hides shared places.
const sharedPlacesLayerKey = 'map.sharedPlaces';

String _goneKey(String radioKey) => 'shared_places.gone:$radioKey';

/// Whether the map shows shared places. On until turned off.
final sharedPlacesLayerProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(sharedPlacesLayerKey)
      .map((m) => m[''] != '0'),
);

/// Shows or hides shared places on the map.
Future<void> setSharedPlacesLayer(MeshStore store, bool on) => on
    ? store.removeSetting(sharedPlacesLayerKey)
    : store.saveSetting(sharedPlacesLayerKey, '0');

/// A place someone shared, where it is now and where it was.
final class SharedPlace {
  const SharedPlace({
    required this.key,
    required this.message,
    required this.at,
    required this.name,
    this.trail = const [],
  });

  /// The same for every time it's shared; see [sharedPlaceKey].
  final String key;

  /// The message that shared it last.
  final Message message;
  final LatLng at;

  /// Empty when it came without one.
  final String name;

  /// Where it was before, oldest first.
  final List<LatLng> trail;
}

/// What tells the place [name] in [m] from every other. [mark] is the
/// chat's, see [chatMark], so a channel's slot doesn't matter.
String sharedPlaceKey(Message m, String mark, String name, LatLng at) {
  final who = m.outgoing
      ? 'me'
      : m.kind == MessageKind.direct
      ? 'a:${m.authorPrefix ?? ''}'
      : m.signer == null
      ? 'n:${m.senderName ?? ''}'
      : m.signatureValid == true
      ? 'k:${m.signer}'
      : 'x:${m.senderName ?? ''}';
  // Without a name there is nothing that could move.
  final what = name.isEmpty ? '@${placeDigits(at)}' : '=$name';
  return jsonEncode([mark, who, what]);
}

/// How a place was taken off the map.
typedef PlaceGone = ({
  /// The last message that had been seen of it.
  int seen,

  /// Whether it stays off when it is shared again.
  bool forGood,
});

/// Puts the places in [messages] together, newest first. [marks] has the
/// mark of each chat; a chat without one is left out.
List<SharedPlace> gatherSharedPlaces(
  Iterable<Message> messages, {
  required Map<String, String> marks,
  Map<String, PlaceGone> gone = const {},
  DateTime? since,
}) {
  final from = since?.millisecondsSinceEpoch ?? 0;
  final sorted = [...messages]..sort((a, b) => a.id.compareTo(b.id));
  final found = <String, SharedPlace>{};
  for (final m in sorted) {
    if (m.storedAt < from) continue;
    if (m.outgoing &&
        (m.status == MessageStatus.failed ||
            m.status == MessageStatus.waiting ||
            m.status == MessageStatus.held)) {
      continue;
    }
    final post = parsePlacePost(m.body);
    final mark = marks[m.thread];
    if (post == null || post.tracked || mark == null) continue;
    final key = sharedPlaceKey(m, mark, post.label, post.at);
    final before = found.remove(key);
    final trail = [
      ...?before?.trail,
      if (before != null && before.at != post.at) before.at,
    ];
    found[key] = SharedPlace(
      key: key,
      message: m,
      at: post.at,
      name: post.label,
      trail: trail.length > maxPlaceTrail
          ? trail.sublist(trail.length - maxPlaceTrail)
          : trail,
    );
  }
  return [
    for (final place in found.values.toList().reversed)
      if (gone[place.key] case final off
          when off == null || (!off.forGood && off.seen < place.message.id))
        place,
  ].take(maxSharedPlaces).toList();
}

Map<String, PlaceGone> _readGone(String? raw) {
  if (raw == null) return const {};
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const {};
  }
  return {
    if (stored is Map<String, Object?>)
      for (final MapEntry(:key, :value) in stored.entries)
        if (value case [final int seen, final bool forGood])
          key: (seen: seen, forGood: forGood),
  };
}

String? _writeGone(Map<String, PlaceGone> gone) {
  if (gone.isEmpty) return null;
  final kept = gone.entries.toList();
  return jsonEncode({
    for (final e in kept.skip(
      kept.length > maxPlacesGone ? kept.length - maxPlacesGone : 0,
    ))
      e.key: [e.value.seen, e.value.forGood],
  });
}

/// Takes [place] off the map: until it's shared again, or [forGood].
Future<void> takeSharedPlaceOff(
  MeshStore store,
  SharedPlace place, {
  required bool forGood,
}) => store.changeSetting(
  _goneKey(place.message.radioKey),
  (raw) => _writeGone({
    for (final e in _readGone(raw).entries)
      if (e.key != place.key) e.key: e.value,
    place.key: (seen: place.message.id, forGood: forGood),
  }),
);

/// Puts [place] back after [takeSharedPlaceOff].
Future<void> putSharedPlaceBack(MeshStore store, SharedPlace place) =>
    store.changeSetting(
      _goneKey(place.message.radioKey),
      (raw) => _writeGone({
        for (final e in _readGone(raw).entries)
          if (e.key != place.key) e.key: e.value,
      }),
    );

SimpleSelectStatement<$MessagesTable, Message> _posts(
  MeshDatabase db,
  String radioKey,
) => db.select(db.messages)
  ..where(
    (m) =>
        m.radioKey.equals(radioKey) &
        m.textType.equals(TextType.cliData.value).not() &
        m.body.like('m:%,%|%') &
        CustomExpression<bool>(MeshStore.shownSql('')),
  )
  ..orderBy([(m) => OrderingTerm.desc(m.id)]);

Map<String, String> _marksOf(List<Channel> channels, Iterable<Message> posts) =>
    {
      for (final c in channels) Threads.channel(c.slot): channelChatMark(c),
      for (final m in posts)
        if (m.kind == MessageKind.direct) m.thread: m.thread,
    };

/// Forgets places that were taken off the map once no message about them is
/// left, so the list doesn't outlive the chats it came from.
Future<void> tidyPlacesGone(
  MeshDatabase db,
  MeshStore store,
  String radioKey,
) async {
  final raw = await store.setting(_goneKey(radioKey));
  if (raw == null) return;
  final posts = await _posts(db, radioKey).get();
  final marks = _marksOf(await store.channels(radioKey), posts);
  final still = {
    for (final m in posts)
      if (parsePlacePost(m.body) case final post?)
        if (marks[m.thread] case final mark?)
          sharedPlaceKey(m, mark, post.label, post.at),
  };
  await store.changeSetting(
    _goneKey(radioKey),
    (raw) => _writeGone({
      for (final e in _readGone(raw).entries)
        if (still.contains(e.key)) e.key: e.value,
    }),
  );
}

/// The block lists as stored, so the chats are read again when they change.
final _blockListsProvider = StreamProvider.autoDispose<String>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix('blocked_')
      .map((m) => m.entries.map((e) => '${e.key}=${e.value}').join('\n')),
);

final _goneProvider = StreamProvider.autoDispose
    .family<Map<String, PlaceGone>, String>(
      (ref, radioKey) => ref
          .watch(storeProvider)
          .watchSettingsWithPrefix(_goneKey(radioKey))
          .map((m) => _readGone(m[''])),
    );

final _postsProvider = StreamProvider.autoDispose.family<List<Message>, String>(
  (ref, radioKey) {
    ref.watch(_blockListsProvider);
    final since = ref
        .read(safetyClockProvider)()
        .subtract(sharedPlacesKeep)
        .millisecondsSinceEpoch;
    return (_posts(ref.watch(databaseProvider), radioKey)
          ..where((m) => m.storedAt.isBiggerOrEqualValue(since))
          ..limit(_maxPosts))
        .watch();
  },
);

/// The places shared in the chats of a radio in the last week, newest
/// first. None while the cover is up.
final sharedPlacesProvider = Provider.autoDispose
    .family<List<SharedPlace>, String>((ref, radioKey) {
      if (ref.watch(coverModeProvider)) return const [];
      final gone = ref.watch(_goneProvider(radioKey)).value;
      final posts = ref.watch(_postsProvider(radioKey)).value;
      // Until both are read, something taken off could flash up.
      if (gone == null || posts == null) return const [];
      return gatherSharedPlaces(
        posts,
        marks: _marksOf(
          ref.watch(channelsProvider(radioKey)).value ?? const [],
          posts,
        ),
        gone: gone,
        since: ref.read(safetyClockProvider)().subtract(sharedPlacesKeep),
      );
    });

// Calls for help

/// How long the position in a call for help stays on the map.
const helpCallsKeep = Duration(hours: 24);

/// A call for help that isn't over. [message] is the newest one of its
/// sender, [placed] the newest that said where they are, which can be an
/// earlier one.
typedef HelpCall = ({Message message, Message? placed});

/// The open call for help of each sender in [messages], which are oldest
/// first, unless they said later that they are safe.
///
/// On a channel anyone can use a name. So calls with a good signature are
/// kept by their signer, apart from calls under the same name without one,
/// and nobody else can replace or end them. A signed all clear also ends the
/// calls under that name without a signature.
List<HelpCall> openCalls(Iterable<Message> messages) {
  final calls = <String, HelpCall>{};
  for (final m in messages) {
    if (m.outgoing) continue;
    final name = jsonEncode([m.thread, m.authorPrefix, m.senderName]);
    final signed = m.signatureValid == true && m.signer != null
        ? jsonEncode([m.thread, m.signer])
        : null;
    if (!EmergencyText.needsHelp(m.body) && saysAllClear(m.body)) {
      calls
        ..remove(name)
        ..remove(signed);
    } else if (isCallForHelp(m.body)) {
      final before = calls.remove(signed ?? name);
      calls[signed ?? name] = (
        message: m,
        placed: helpPosition(m) == null ? before?.placed : m,
      );
    }
  }
  return calls.values.toList();
}

/// The most messages looked through for calls for help.
const _maxForCalls = 3000;

final _callsProvider = StreamProvider.autoDispose
    .family<List<HelpCall>, String>((ref, radioKey) {
      if (ref.watch(coverModeProvider)) return Stream.value(const []);
      ref.watch(_blockListsProvider);
      final db = ref.watch(databaseProvider);
      final clock = ref.read(safetyClockProvider);
      final since = clock().subtract(helpCallsKeep);
      return (db.select(db.messages)
            ..where(
              (m) =>
                  m.radioKey.equals(radioKey) &
                  m.outgoing.equals(false) &
                  m.textType.equals(TextType.cliData.value).not() &
                  m.storedAt.isBiggerOrEqualValue(
                    since.millisecondsSinceEpoch,
                  ) &
                  CustomExpression<bool>(MeshStore.shownSql('')),
            )
            ..orderBy([(m) => OrderingTerm.desc(m.id)])
            ..limit(_maxForCalls))
          .watch()
          .map((all) => openCalls(all.reversed));
    });

/// The calls for help heard in the last day that aren't over, newest first.
/// No filter on the map goes for these.
final helpCallsProvider = Provider.autoDispose.family<List<HelpCall>, String>(
  (ref, radioKey) => [...?ref.watch(_callsProvider(radioKey)).value?.reversed],
);

/// Whether the node with [publicKey] called [name] may have sent one of
/// [calls]. A channel post only has a name to go by, and in doubt the node
/// is shown.
bool calledForHelp(
  Iterable<HelpCall> calls, {
  required String publicKey,
  required String name,
}) => calls.any(
  (c) => switch (c.message) {
    final m =>
      m.kind == MessageKind.direct
          ? publicKey.startsWith(m.thread.substring(2)) ||
                (m.authorPrefix != null &&
                    publicKey.startsWith(m.authorPrefix!))
          : m.senderName?.trim() == name.trim() ||
                (m.signatureValid == true && m.signer == publicKey),
  },
);

/// Where the sender of the call for help [m] said they are.
LatLng? helpPosition(Message m) => sharedPosition(m.body);
