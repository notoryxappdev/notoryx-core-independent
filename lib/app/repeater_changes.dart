/// Alerts about the repeaters around you: a favourite one that has gone
/// quiet, and one that is near for the first time.
///
/// Near means heard directly, with nobody passing it on. The first list of
/// contacts from a radio is where it starts from, so the repeaters that
/// were always there don't alert.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/discover.dart';
import '../radio/radio.dart';
import 'blocking.dart';
import 'connection.dart';
import 'contact_room.dart' show isFavourite;
import 'cover_mode.dart';
import 'language.dart';
import 'mesh_alerts.dart' show alertTime, lastHeardTimes;
import 'node_journal.dart';
import 'notifications.dart';
import 'safety.dart' show safetyClockProvider;

/// How many alerts are kept for each radio, and how many near repeaters
/// are remembered.
const maxRepeaterAlerts = 50;
const maxNearRepeaters = 500;

/// Which of these alerts are on, for every radio.
@immutable
final class RepeaterAlertSettings {
  const RepeaterAlertSettings({this.quietHours = 24, this.newNearby = false});

  /// How long a favourite repeater may be silent while this app listens, in
  /// hours; 0 for no alert.
  final int quietHours;

  /// Whether to tell about a repeater that is near for the first time.
  final bool newNearby;

  static const key = 'repeater_changes.settings';
  static const quietChoices = [0, 12, 24, 48];

  RepeaterAlertSettings copyWith({int? quietHours, bool? newNearby}) =>
      RepeaterAlertSettings(
        quietHours: quietHours ?? this.quietHours,
        newNearby: newNearby ?? this.newNearby,
      );

  String encode() => jsonEncode({'quiet': quietHours, 'near': newNearby});

  static RepeaterAlertSettings decode(String? raw) {
    const standard = RepeaterAlertSettings();
    if (raw == null) return standard;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return standard;
      return RepeaterAlertSettings(
        quietHours: quietChoices.firstWhere(
          (h) => h == j['quiet'],
          orElse: () => standard.quietHours,
        ),
        newNearby: j['near'] == true,
      );
    } on FormatException {
      return standard;
    }
  }
}

final repeaterAlertSettingsProvider =
    AsyncNotifierProvider<RepeaterAlertSettingsNotifier, RepeaterAlertSettings>(
      RepeaterAlertSettingsNotifier.new,
    );

class RepeaterAlertSettingsNotifier
    extends AsyncNotifier<RepeaterAlertSettings> {
  @override
  Future<RepeaterAlertSettings> build() async => RepeaterAlertSettings.decode(
    await ref.read(storeProvider).setting(RepeaterAlertSettings.key),
  );

  Future<void> save(RepeaterAlertSettings settings) async {
    await future; // or reading the old ones would undo this
    state = AsyncData(settings);
    await ref
        .read(storeProvider)
        .saveSetting(RepeaterAlertSettings.key, settings.encode());
  }
}

enum RepeaterChangeKind { quiet, near }

/// One alert, kept so it can be read again.
@immutable
final class RepeaterChange {
  const RepeaterChange({
    required this.kind,
    required this.key,
    required this.name,
    required this.at,
    this.silence,
  });

  final RepeaterChangeKind kind;
  final String key;
  final String name;

  /// When it was noticed.
  final DateTime at;

  /// How long the repeater had been silent then.
  final Duration? silence;

  Map<String, Object?> _json() => {
    'kind': kind.name,
    'key': key,
    'name': name,
    'at': at.millisecondsSinceEpoch,
    'silent': ?silence?.inMinutes,
  };

  static RepeaterChange? _decode(Object? j) => switch (j) {
    {
      'kind': final String kind,
      'key': final String key,
      'name': final String name,
      'at': final int at,
    } =>
      switch (RepeaterChangeKind.values.asNameMap()[kind]) {
        final kind? => RepeaterChange(
          kind: kind,
          key: key,
          name: name,
          at: DateTime.fromMillisecondsSinceEpoch(at),
          silence: switch (j) {
            {'silent': final int minutes} => Duration(minutes: minutes),
            _ => null,
          },
        ),
        null => null,
      },
    _ => null,
  };
}

/// What the alerts remember about a radio's repeaters.
@immutable
final class RepeaterWatchState {
  const RepeaterWatchState({
    this.started = false,
    this.checked = false,
    this.near = const [],
    this.told = const {},
    this.silent = const {},
    this.changes = const [],
  });

  /// Whether the first contact list was taken in.
  final bool started;

  /// Whether silence was looked for before. What was silent already the
  /// first time is remembered without telling, so there is no flood of
  /// alerts about old favourites.
  final bool checked;

  /// Repeaters that were heard directly at some time, the newest last.
  final List<String> near;

  /// The favourites already told about, with when each was last heard
  /// then, Unix milliseconds. One heard again since can alert again.
  final Map<String, int> told;

  /// For each favourite, when it was last heard and how long this app has
  /// listened since without hearing it, both in milliseconds. Time without
  /// a radio says nothing about the repeater.
  final Map<String, ({int heard, int listened})> silent;

  /// The alerts so far, the newest first.
  final List<RepeaterChange> changes;

  static String settingFor(String radioKey) => 'repeater_changes:$radioKey';

  RepeaterWatchState copyWith({
    bool? started,
    bool? checked,
    List<String>? near,
    Map<String, int>? told,
    Map<String, ({int heard, int listened})>? silent,
    List<RepeaterChange>? changes,
  }) => RepeaterWatchState(
    started: started ?? this.started,
    checked: checked ?? this.checked,
    near: near ?? this.near,
    told: told ?? this.told,
    silent: silent ?? this.silent,
    changes: changes ?? this.changes,
  );

  /// With [change] on top of the list.
  RepeaterWatchState noting(RepeaterChange change) =>
      copyWith(changes: [change, ...changes.take(maxRepeaterAlerts - 1)]);

  String encode() => jsonEncode({
    'started': started,
    'checked': checked,
    'near': near,
    'told': told,
    'silent': {
      for (final MapEntry(:key, :value) in silent.entries)
        key: [value.heard, value.listened],
    },
    'changes': [for (final c in changes) c._json()],
  });

  static RepeaterWatchState decode(String? raw) {
    if (raw == null) return const RepeaterWatchState();
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const RepeaterWatchState();
      return RepeaterWatchState(
        started: j['started'] == true,
        checked: j['checked'] == true,
        near: [
          if (j['near'] case final List<Object?> near)
            ...near.whereType<String>(),
        ],
        told: {
          if (j['told'] case final Map<Object?, Object?> told)
            for (final MapEntry(:key, :value) in told.entries)
              if (key is String && value is int) key: value,
        },
        silent: {
          if (j['silent'] case final Map<Object?, Object?> silent)
            for (final MapEntry(:key, :value) in silent.entries)
              if ((key, value) case (
                final String key,
                [final int heard, final int listened],
              ))
                key: (heard: heard, listened: listened),
        },
        changes: [
          if (j['changes'] case final List<Object?> changes)
            for (final c in changes) ?RepeaterChange._decode(c),
        ],
      );
    } on FormatException {
      return const RepeaterWatchState();
    }
  }
}

/// Takes in that the repeaters [keys] are near. The first time ever, they
/// and [baseline] are only remembered. Returns the new state and the ones
/// near for the first time.
({RepeaterWatchState state, List<String> fresh}) noteNear(
  RepeaterWatchState before, {
  required Iterable<String> keys,
  Iterable<String> baseline = const [],
}) {
  if (!before.started) {
    final near = {...before.near, ...baseline, ...keys}.toList();
    return (state: before.copyWith(started: true, near: near), fresh: const []);
  }
  final known = before.near.toSet();
  final fresh = [
    for (final k in keys)
      if (known.add(k)) k,
  ];
  if (fresh.isEmpty) return (state: before, fresh: const []);
  final near = [...before.near, ...fresh];
  return (
    state: before.copyWith(
      near: near.length > maxNearRepeaters
          ? near.sublist(near.length - maxNearRepeaters)
          : near,
    ),
    fresh: fresh,
  );
}

/// The nodes the journal says [radioKey] heard with nobody in between.
Future<Set<String>> directlyLogged(MeshDatabase db, String radioKey) async {
  final rows =
      await (db.selectOnly(db.journalSightings, distinct: true)
            ..addColumns([db.journalSightings.nodeKey])
            ..where(
              db.journalSightings.radioKey.equals(radioKey) &
                  db.journalSightings.hops.equals(0),
            ))
          .get();
  return {for (final r in rows) r.read(db.journalSightings.nodeKey)!};
}

/// The favourites in [lastHeard] that weren't heard in [limit] or more of
/// listening, and not told about since they were last heard. [listened] is
/// how long this app has listened since the last look. What was silent that
/// long already the first time ever is only remembered.
({RepeaterWatchState state, Map<String, Duration> quiet}) noteQuiet(
  RepeaterWatchState before, {
  required Map<String, DateTime> lastHeard,
  required DateTime now,
  required Duration limit,
  required Duration listened,
}) {
  final quiet = <String, Duration>{};
  final told = <String, int>{};
  final silent = <String, ({int heard, int listened})>{};
  for (final MapEntry(:key, value: heard) in lastHeard.entries) {
    final silence = now.difference(heard);
    final last = before.silent[key];
    final at = math.max(heard.millisecondsSinceEpoch, last?.heard ?? 0);
    // A little later than before is the same silence: the radio and the
    // phone don't note it to the second.
    bool sameAs(int? earlier) => earlier != null && at - earlier <= 60000;
    final since = last == null
        ? 0
        : sameAs(last.heard)
        ? last.listened + listened.inMilliseconds
        : math.min(
            listened.inMilliseconds,
            math.max(0, silence.inMilliseconds),
          );
    silent[key] = (
      heard: sameAs(last?.heard) ? last!.heard : at,
      listened: since,
    );
    if (before.told[key] case final earlier? when sameAs(earlier)) {
      told[key] = earlier;
    } else if (!before.checked && silence >= limit) {
      told[key] = at;
    } else if (since >= limit.inMilliseconds) {
      told[key] = at;
      quiet[key] = now.difference(DateTime.fromMillisecondsSinceEpoch(at));
    }
  }
  return (
    state: before.copyWith(checked: true, told: told, silent: silent),
    quiet: quiet,
  );
}

/// The alerts of [radioKey], the newest first.
final repeaterChangesProvider =
    StreamProvider.family<List<RepeaterChange>, String>(
      (ref, radioKey) => uncovered(
        ref,
        const [],
        () => ref
            .watch(storeProvider)
            .watchSettingsWithPrefix(RepeaterWatchState.settingFor(radioKey))
            .map((s) => RepeaterWatchState.decode(s['']).changes),
      ),
    );

/// Empties the list of alerts. What is known about the repeaters stays, so
/// nothing alerts a second time.
Future<void> clearRepeaterChanges(MeshStore store, String radioKey) =>
    store.changeSetting(
      RepeaterWatchState.settingFor(radioKey),
      (raw) => raw == null
          ? null
          : RepeaterWatchState.decode(raw).copyWith(changes: const []).encode(),
    );

/// How often to look for silence, and how long to let a new connection
/// bring its news first.
const repeaterCheckEvery = Duration(minutes: 10);
const repeaterCheckFirst = Duration(minutes: 3);

/// Watches the connected radio's repeaters and notifies about changes.
final repeaterChangeWatcherProvider = Provider<RepeaterChangeWatcher?>((ref) {
  ref.listen(repeaterAlertSettingsProvider, (_, _) {}); // keeps it loaded
  final connected = ref.watch(
    connectionProvider.select(
      (s) => s is Connected ? (key: s.radio.key, sync: s.sync) : null,
    ),
  );
  if (connected == null) return null;
  final watcher = RepeaterChangeWatcher._(ref, connected.key, connected.sync);
  ref.onDispose(watcher._close);
  return watcher;
});

class RepeaterChangeWatcher {
  RepeaterChangeWatcher._(this._ref, this.radioKey, MeshSync sync)
    : _session = sync.session {
    if (_session.away == null) _since = _now();
    _subs = [
      _session.awayChanges.listen((away) {
        _bank();
        _since = away == null ? _now() : null;
      }),
      sync.heard.listen((rx) {
        // On someone else's network nobody heard is near home.
        if (_session.away != null) return;
        final heard = advertIn(rx);
        if (heard == null) return;
        final (:header, :advert) = heard;
        final flooded =
            header.route == RouteKind.flood ||
            header.route == RouteKind.transportFlood;
        if (!flooded ||
            header.hopCount > 0 ||
            advert.type != NodeType.repeater.value) {
          return;
        }
        final key = advert.publicKey.toLowerCase();
        if (key == radioKey) return;
        unawaited(near({key: advert.name ?? ''}));
      }),
      _session.pushes.listen((push) {
        if (push is! ControlData || _session.away != null) return;
        final answer = parseDiscoverAnswer(push.payload);
        if (answer == null) return;
        final key = answer.publicKey.toLowerCase();
        _answered[key] = _now();
        unawaited(near({key: ''}));
      }),
    ];
    _timers = [
      Timer(repeaterCheckFirst, () => unawaited(check())),
      Timer.periodic(repeaterCheckEvery, (_) {
        unawaited(near(const {}));
        unawaited(check());
      }),
    ];
    unawaited(near(const {}));
  }

  final Ref _ref;
  final String radioKey;
  final RadioSession _session;

  /// When each repeater last answered who is near. The contact list and the
  /// journal don't note that as hearing it.
  final _answered = <String, DateTime>{};

  /// Listening since then, or null while on another network, and how much
  /// of it isn't counted yet.
  DateTime? _since;
  Duration _listened = Duration.zero;

  /// Counts the listening until now. The checks come every
  /// [repeaterCheckEvery], so a longer gap means the phone was asleep, and
  /// the rest of it isn't counted.
  void _bank() {
    final since = _since;
    if (since == null) return;
    final now = _now();
    final gap = now.difference(since);
    _since = now;
    if (gap.isNegative) return; // the clock was put back
    _listened += gap > repeaterCheckEvery * 2 ? repeaterCheckEvery : gap;
  }

  DateTime _now() => _ref.read(safetyClockProvider)();
  late final List<StreamSubscription<Object?>> _subs;
  late final List<Timer> _timers;
  Future<void> _work = Future.value();

  /// Known this session, so a repeater heard every minute costs nothing.
  final _seen = <String>{};

  void _close() {
    for (final t in _timers) {
      t.cancel();
    }
    for (final s in _subs) {
      unawaited(s.cancel());
    }
  }

  MeshStore get _store => _ref.read(storeProvider);
  AppLocalizations get _l10n => _ref.read(appL10nProvider);

  Future<void> _inTurn(Future<void> Function() job) =>
      _work = _work.then((_) async {
        if (!_ref.mounted) return;
        try {
          await job();
        } on Object catch (e) {
          if (_ref.mounted) {
            _ref.read(connectionLogProvider).add('repeater alerts: $e');
          }
        }
      });

  bool _direct(Contact c) =>
      c.type == NodeType.repeater.value &&
      c.outPathLength != pathUnknown &&
      c.outPathLength & 0x3F == 0;

  /// Takes in that the repeaters in [heard], by key with a name, were heard
  /// directly.
  Future<void> near(Map<String, String> heard) {
    final keys = {
      for (final k in heard.keys)
        if (!_seen.contains(k)) k,
    };
    if (keys.isEmpty && heard.isNotEmpty) return Future.value();
    return _inTurn(() async {
      final contacts = await _store.contacts(radioKey);
      final names = {
        for (final c in contacts) c.publicKey.toLowerCase(): c.name,
      };
      if (!_ref.mounted) return;
      final settings = await _ref.read(repeaterAlertSettingsProvider.future);
      final blocked = await readBlockList(_store);
      final journal = await loggedNodes(_ref.read(databaseProvider), radioKey);
      final direct = await directlyLogged(
        _ref.read(databaseProvider),
        radioKey,
      );
      if (!_ref.mounted) return;
      for (final n in journal) {
        if (n.name.isNotEmpty) names.putIfAbsent(n.nodeKey, () => n.name);
      }
      final now = _ref.read(safetyClockProvider)();
      final told = <RepeaterChange>[];
      await _store.changeSetting(RepeaterWatchState.settingFor(radioKey), (
        raw,
      ) {
        final before = RepeaterWatchState.decode(raw);
        final noted = noteNear(
          before,
          keys: {
            ...keys,
            for (final c in contacts)
              if (_direct(c)) c.publicKey.toLowerCase(),
          },
          baseline: direct,
        );
        var state = noted.state;
        for (final key in noted.fresh) {
          // Remembered either way, so switching the alert on later doesn't
          // bring up everything heard until then.
          if (!settings.newNearby || blocked.keys.contains(key)) continue;
          final name = names[key] ?? heard[key] ?? '';
          final change = RepeaterChange(
            kind: RepeaterChangeKind.near,
            key: key,
            name: name.isEmpty ? key.substring(0, 8).toUpperCase() : name,
            at: now,
          );
          told.add(change);
          state = state.noting(change);
        }
        return identical(state, before) ? raw : state.encode();
      });
      _seen.addAll(keys);
      _tell(told);
    });
  }

  /// Looks which favourite repeaters have gone quiet.
  Future<void> check() => _inTurn(() async {
    _bank();
    final settings = await _ref.read(repeaterAlertSettingsProvider.future);
    if (settings.quietHours == 0 || !_ref.mounted) return;
    final contacts = await _store.contacts(radioKey);
    final favourites = {
      for (final c in contacts)
        if (isFavourite(c) && c.type == NodeType.repeater.value)
          c.publicKey: c.name,
    };
    if (!_ref.mounted) return;
    final now = _ref.read(safetyClockProvider)();
    final times = await lastHeardTimes(
      _store,
      radioKey,
      logged: await loggedNodes(_ref.read(databaseProvider), radioKey),
      now: now,
    );
    DateTime? heard(String key) =>
        switch ((times[key], _answered[key.toLowerCase()])) {
          (final time?, final answer?) => answer.isAfter(time) ? answer : time,
          (final time, final answer) => time ?? answer,
        };
    final told = <RepeaterChange>[];
    final listened = _listened;
    _listened = Duration.zero;
    await _store.changeSetting(RepeaterWatchState.settingFor(radioKey), (raw) {
      final before = RepeaterWatchState.decode(raw);
      final noted = noteQuiet(
        before,
        lastHeard: {for (final key in favourites.keys) key: ?heard(key)},
        now: now,
        listened: listened,
        limit: Duration(hours: settings.quietHours),
      );
      var state = noted.state;
      for (final MapEntry(:key, value: silence) in noted.quiet.entries) {
        final change = RepeaterChange(
          kind: RepeaterChangeKind.quiet,
          key: key,
          name: favourites[key]!,
          at: now,
          silence: silence,
        );
        told.add(change);
        state = state.noting(change);
      }
      return state.encode();
    });
    _tell(told);
  });

  void _tell(List<RepeaterChange> changes) {
    if (!_ref.mounted) return;
    for (final c in changes) {
      final (:title, :body) = repeaterChangeText(_l10n, c);
      unawaited(
        _ref
            .read(messageNotifierProvider)
            .show(
              id: 'chg|${c.kind.name}|${c.key}'.hashCode & 0x7fffffff,
              title: title,
              body: body,
              chat: (thread: '', title: '', isChannel: false),
              kind: AlertKind.mesh,
              radioKey: radioKey,
            ),
      );
    }
  }
}

/// What the notification and the list say about [c].
({String title, String body}) repeaterChangeText(
  AppLocalizations l10n,
  RepeaterChange c,
) => switch (c.kind) {
  RepeaterChangeKind.quiet => (
    title: l10n.chgQuietTitle(c.name),
    body: l10n.chgQuietBody(alertTime(l10n, c.silence ?? Duration.zero)),
  ),
  RepeaterChangeKind.near => (
    title: l10n.chgNearTitle(c.name),
    body: l10n.chgNearBody,
  ),
};
