/// Taking contacts that haven't been heard for a long time off the radio by
/// itself, so it has room for new ones. Off unless the person turns it on.
///
/// This changes the radio, so whoever it isn't sure about stays.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'follow.dart';
import 'hop_names.dart';
import 'route_planner.dart';
import 'safety.dart';
import 'stale_nodes.dart';
import 'zone_alerts.dart';

/// How many days someone may go unheard; 0 is off.
const cleanupChoices = [0, 7, 14, 30, 90];

/// The least time between two looks through the contacts.
const cleanupEvery = Duration(hours: 6);

/// How many go before a pause.
const _atATime = 5;

/// Enough to remember everyone from a full radio.
const _maxRemembered = 500;

const _prefix = 'node_cleanup:';

/// The pause after a few removals, so whatever the person asks of the radio
/// meanwhile comes first.
final cleanupPauseProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

/// Someone who was taken off the radio, and when.
typedef RemovedContact = ({DiscoveredData node, DateTime at});

/// The choice for one radio, and what came of it.
final class CleanupState {
  const CleanupState({
    this.days = 0,
    this.checked,
    this.since,
    this.removed = const [],
  });

  /// How long someone may go unheard; 0 is off.
  final int days;

  /// When the contacts were last looked through.
  final DateTime? checked;

  /// Set when the app or the radio had been away for long, or the phone's
  /// clock changed: the days count from here, as everyone would seem old at
  /// once.
  final DateTime? since;

  /// Newest first.
  final List<RemovedContact> removed;

  /// Nobody is removed before this. Null when nothing holds it back.
  DateTime? get waitsUntil =>
      days == 0 ? null : since?.add(Duration(days: days));

  CleanupState copyWith({
    DateTime? checked,
    DateTime? since,
    List<RemovedContact>? removed,
  }) => CleanupState(
    days: days,
    checked: checked ?? this.checked,
    since: since ?? this.since,
    removed: removed ?? this.removed,
  );

  String encode() => jsonEncode({
    'days': days,
    'checked': checked?.millisecondsSinceEpoch,
    'since': since?.millisecondsSinceEpoch,
    'removed': [
      for (final (:node, :at) in removed)
        {...node.toJson(), 'at': at.millisecondsSinceEpoch},
    ],
  });

  /// Off when [raw] can't be read.
  static CleanupState decode(String? raw) {
    if (raw == null) return const CleanupState();
    DateTime? time(Object? ms) =>
        ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    try {
      final stored = jsonDecode(raw) as Map<String, Object?>;
      return CleanupState(
        days: stored['days']! as int,
        checked: time(stored['checked']),
        since: time(stored['since']),
        removed: [
          for (final entry in stored['removed']! as List<Object?>)
            if (entry case final Map<String, Object?> json)
              (node: DiscoveredData.fromJson(json), at: time(json['at'])!),
        ],
      );
    } on Object {
      return const CleanupState();
    }
  }
}

final cleanupStateProvider = StreamProvider.family<CleanupState, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix('$_prefix$radioKey')
      .map((settings) => CleanupState.decode(settings[''])),
);

Future<void> _change(
  MeshStore store,
  String radioKey,
  CleanupState Function(CleanupState now) change,
) => store.changeSetting(
  '$_prefix$radioKey',
  (raw) => change(CleanupState.decode(raw)).encode(),
);

/// Stops removing contacts from a radio. The list of who went stays.
Future<void> stopCleanup(MeshStore store, String radioKey) => _change(
  store,
  radioKey,
  (now) => CleanupState(
    checked: now.checked,
    since: now.since,
    removed: now.removed,
  ),
);

/// Whether a clock showing [time] was never set: many radios start counting
/// in May 2024, and phones long before that.
bool _neverSet(DateTime time) => time.isBefore(DateTime.utc(2025));

/// Whether [time], as a radio tells it, is from a clock never set. Some start
/// at 1 March 2026, so the months after that can't be told from real ones.
bool _unsetRadio(DateTime time) =>
    _neverSet(time) ||
    (!time.isBefore(DateTime.utc(2026, 3)) &&
        time.isBefore(DateTime.utc(2026, 9)));

/// The last sign of life from [contact], or null when it can't be known: when
/// the radio last heard them, the time in their last advert, and when this
/// phone last heard them ([byPhone]). Messages needn't be looked at, since
/// anyone with messages stays whatever their age.
DateTime? lastSignOfLife(Contact contact, DateTime? byPhone, DateTime now) {
  final onRadio = advertTime(contact.lastModified);
  final advert = plausibleHeard(advertTime(contact.lastAdvert), now);
  final advertCounts = advert != null && !_unsetRadio(advert);
  if (onRadio != null && _unsetRadio(onRadio)) {
    // The radio heard them, but nobody knows when. That can be later than
    // this phone did.
    if (!advertCounts) return null;
    return _latest([advert, ?byPhone]);
  }
  return _latest([?onRadio, if (advertCounts) advert, ?byPhone]);
}

/// The latest of [times], leaving out those from a clock never set.
DateTime? _latest(Iterable<DateTime> times) {
  final real = times.where((t) => !_neverSet(t));
  return real.isEmpty ? null : real.reduce((a, b) => a.isAfter(b) ? a : b);
}

/// How long the app may go without looking and still believe the ages it
/// sees. If the radio was off meanwhile, or the phone's clock went ahead,
/// everyone looks older than they are.
Duration _longestGap(int days) => Duration(days: math.min(14, days ~/ 2 + 1));

/// Looks after the connected radio's contacts. Null while none is connected.
final nodeCleanerProvider = Provider<NodeCleaner?>((ref) {
  // Connected means its contacts have been read. Changing a radio setting
  // keeps the same sync, so it doesn't start over.
  final sync = ref.watch(
    connectionProvider.select((s) => s is Connected ? s.sync : null),
  );
  final radioKey = sync?.radio?.key;
  if (sync == null || radioKey == null) return null;
  final cleaner = NodeCleaner(ref, sync, radioKey);
  final log = ref.read(connectionLogProvider);
  void look() =>
      unawaited(cleaner.look().onError((e, _) => log.add('old contacts: $e')));
  look();
  final timer = Timer.periodic(const Duration(hours: 1), (_) => look());
  ref.onDispose(timer.cancel);
  return cleaner;
});

/// A contact whose last sign of life was at [last].
typedef QuietContact = ({Contact contact, DateTime last});

class NodeCleaner {
  NodeCleaner(this._ref, this._sync, this.radioKey)
    : _store = _ref.read(storeProvider),
      _clock = _ref.read(safetyClockProvider),
      _pause = _ref.read(cleanupPauseProvider);

  final Ref _ref;
  final MeshSync _sync;
  final String radioKey;
  final MeshStore _store;
  final DateTime Function() _clock;
  final Duration _pause;

  Future<CleanupState> _state() async =>
      CleanupState.decode(await _store.setting('$_prefix$radioKey'));

  /// Removes whoever has become too old, if it's on and time to look again.
  /// Throws a [RadioRequestException] when the radio stops it halfway.
  Future<void> look() async {
    final now = _clock();
    final state = await _state();
    if (state.days == 0 || _neverSet(now)) return;
    final gap = switch (state.checked) {
      final checked? => now.difference(checked),
      null => null,
    };
    if (gap != null && gap.abs() < cleanupEvery) return;
    final startOver =
        gap == null || gap.isNegative || gap >= _longestGap(state.days);
    final since = startOver ? now : state.since;
    final waits = since != null && now.difference(since).inDays < state.days;
    if (!waits) await _sync.readAllContacts();
    await _change(
      _store,
      radioKey,
      (current) => current.copyWith(checked: now, since: since),
    );
    if (waits) return;
    await _remove(state.days, [
      for (final q in await quietFor(state.days)) q.contact.publicKey,
    ]);
  }

  /// Reads the contacts from the radio again, so [quietFor] judges by what it
  /// knows now. Throws a [RadioRequestException] when it can't.
  Future<void> refresh() => _sync.readAllContacts();

  /// Turns it on for [days] and removes [agreed], the contacts the person was
  /// shown and said yes to. Throws a [RadioRequestException] when the radio
  /// stops it halfway; the others go next time.
  Future<void> start(int days, List<String> agreed) async {
    final now = _clock();
    final newest = (await _signs(now)).newest;
    // When nobody has been heard for a while, the radio was probably off, and
    // the person wasn't shown who will seem old once it hears someone again.
    final wasQuiet = newest == null || now.difference(newest).inDays >= 1;
    await _change(_store, radioKey, (current) {
      final since = current.since;
      final waits = since != null && now.difference(since).inDays < days;
      return CleanupState(
        days: days,
        checked: now,
        since: waits
            ? since
            : wasQuiet
            ? now
            : null,
        removed: current.removed,
      );
    });
    await _remove(days, agreed);
  }

  /// The contacts, the last sign of life from each, and when anyone at all
  /// was last heard.
  Future<
    ({List<Contact> contacts, Map<String, DateTime> signs, DateTime? newest})
  >
  _signs(DateTime now) async {
    final contacts = await _store.contacts(radioKey);
    final heard = await _store.watchHeardTimes(radioKey).first;
    final signs = {
      for (final c in contacts)
        c.publicKey: ?lastSignOfLife(c, heard[c.publicKey], now),
    };
    return (
      contacts: contacts,
      signs: signs,
      // A time still to come is from a clock that was ahead.
      newest: _latest(
        [...signs.values, ...heard.values].where((t) => !t.isAfter(now)),
      ),
    );
  }

  /// Who would be removed for going unheard for [days], the longest first.
  Future<List<QuietContact>> quietFor(int days) async {
    if (!_ref.mounted) return const [];
    // Whoever the person has open at the moment.
    final open = [
      ?_ref.read(openThreadProvider),
      ?_ref.read(followProvider)?.nodeKey,
      ..._ref.read(serverRolesProvider).keys,
    ];
    final now = _clock();
    final (:contacts, :signs, :newest) = await _signs(now);
    // Counts up to when anyone at all was heard: where nobody is in reach,
    // the silence says nothing about them.
    final until = newest != null && newest.isBefore(now) ? newest : now;
    final quiet = {
      for (final c in contacts)
        // Any flag is a choice the person made: a favourite, or someone
        // allowed to ask this radio for things.
        if (c.flags == 0)
          if (signs[c.publicKey] case final last?
              when until.difference(last).inDays >= days)
            c.publicKey: last,
    };
    if (quiet.isEmpty) return const [];

    final zones = ZoneSettings.decode(await _store.setting(ZoneSettings.key));
    final kept = {
      // The others hold what the app worked out by itself.
      ...await _store.inUse(
        quiet.keys,
        except: [_prefix, hopNamesSetting, AnswerTimes.settings],
      ),
      if (zones.enabled)
        for (final person in watchedPeople(zones, contacts)) person.key,
    };
    quiet.removeWhere(
      (key, _) =>
          kept.contains(key) ||
          open.any((o) => o.contains(key.substring(0, 12))),
    );

    // Repeaters on the way to someone who stays, by the start of their key.
    final hops = {
      for (final c in contacts)
        if (!quiet.containsKey(c.publicKey)) ...?routeHops(c),
    };
    return [
      for (final c in contacts)
        if (quiet[c.publicKey] case final last?)
          if (NodeType.fromByte(c.type) == NodeType.chat ||
              !hops.any(c.publicKey.startsWith))
            (contact: c, last: last),
    ]..sort((a, b) => a.last.compareTo(b.last));
  }

  Future<void> _remove(int days, List<String> keys) async {
    var gone = 0;
    for (final key in keys) {
      if (gone > 0 && gone % _atATime == 0) await Future<void>.delayed(_pause);
      if (!_ref.mounted || (await _state()).days != days) return;
      // Looks again each time, as they may have been heard or marked since.
      final found = (await quietFor(days))
          .where((q) => q.contact.publicKey == key)
          .firstOrNull;
      if (found == null) continue;
      await _sync.removeContact(PublicKey.fromHex(key));
      gone++;
      final (:contact, :last) = found;
      final removed = (
        node: DiscoveredData(
          radioKey: radioKey,
          publicKey: key,
          name: contact.name,
          type: contact.type,
          latitude: contact.latitude,
          longitude: contact.longitude,
          lastAdvert: contact.lastAdvert,
          heardAt: last.millisecondsSinceEpoch,
        ),
        at: _clock(),
      );
      await _change(
        _store,
        radioKey,
        (current) => current.copyWith(
          removed: [
            removed,
            for (final r in current.removed.take(_maxRemembered - 1))
              if (r.node.publicKey != key) r,
          ],
        ),
      );
    }
  }
}
