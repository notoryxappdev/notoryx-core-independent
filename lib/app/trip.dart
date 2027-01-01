/// The trip: one plan per radio, the checks before setting off, how long
/// each person on the roster has been quiet, and a log of what happened on
/// the way. The roster, the quiet limit and the check-in timer are the ones
/// the Safety page already has.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'automated_text.dart';
import 'battery_level.dart';
import 'collected.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'keep_alive.dart';
import 'notifications.dart';
import 'offline_map_check.dart';
import 'position.dart';
import 'safety.dart';
import 'text_folding.dart';
import 'demo_mode.dart';
import 'language.dart';

/// The longest name a trip can have, in characters.
const maxTripNameLength = 48;

/// The longest note in the trip log, in characters.
const maxTripNoteLength = 500;

/// How many log entries are kept for a radio. The oldest go first.
const maxTripLogEntries = 1000;

/// The version of the exported file's layout.
const tripExportSchema = 1;

/// Below this the radio's battery is worth a warning before a trip.
const tripLowBatteryPercent = 30;

/// A radio's trip plan. Who is on it and how often to check in are kept by
/// the Safety page's own settings.
final class TripPlan {
  const TripPlan({this.name = '', this.startedAt, this.every});

  /// Reads what [encode] wrote. Anything unreadable gives an empty plan.
  factory TripPlan.decode(String? raw) {
    if (raw == null) return const TripPlan();
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final started = json['started'];
      final every = json['every'];
      return TripPlan(
        name: cleanTripName(
          json['name'] is String ? json['name']! as String : '',
        ),
        startedAt: started is int
            ? DateTime.fromMillisecondsSinceEpoch(started)
            : null,
        every: every is int && every > 0 ? Duration(minutes: every) : null,
      );
    } on Object {
      return const TripPlan();
    }
  }

  /// What the person called the trip; empty when they didn't.
  final String name;

  /// When the trip was started; null while it isn't going on. Stored, so a
  /// trip is still going on after the app was closed.
  final DateTime? startedAt;

  /// How often to check in on this trip; null for no timer. Starting the
  /// trip starts the check-in timer with it.
  final Duration? every;

  bool get started => startedAt != null;

  String encode() => jsonEncode({
    'name': name,
    'started': ?startedAt?.millisecondsSinceEpoch,
    'every': ?every?.inMinutes,
  });

  TripPlan copyWith({
    String? name,
    Object? startedAt = _keep,
    Object? every = _keep,
  }) => TripPlan(
    name: name ?? this.name,
    startedAt: startedAt == _keep ? this.startedAt : startedAt as DateTime?,
    every: every == _keep ? this.every : every as Duration?,
  );
}

const _keep = Object();

/// [name] without spaces around it, cut to [maxTripNameLength] characters.
String cleanTripName(String name) {
  final trimmed = name.trim().replaceAll(RegExp(r'\s+'), ' ');
  final letters = trimmed.runes.toList();
  return letters.length <= maxTripNameLength
      ? trimmed
      : String.fromCharCodes(letters.take(maxTripNameLength)).trim();
}

/// What a line of the trip log is about.
enum TripLogKind {
  /// A check-in went out.
  sent('sent'),

  /// Someone on the roster wrote.
  received('received'),
  note('note'),

  /// A note marking a place with no coverage.
  deadZone('dead_zone'),
  radioOn('radio_on'),
  radioOff('radio_off'),

  /// A check-in was missed and the roster was told.
  missed('missed'),
  started('started'),
  ended('ended');

  const TripLogKind(this.id);

  /// How it is stored and exported. Never change one.
  final String id;

  static TripLogKind? byId(Object? id) =>
      values.where((k) => k.id == id).firstOrNull;

  /// What the line is called in the app's language.
  String label(AppLocalizations l10n) => switch (this) {
    sent => l10n.tripLogSent,
    received => l10n.tripLogReceived,
    note => l10n.tripLogNote,
    deadZone => l10n.tripLogDeadZone,
    radioOn => l10n.tripLogRadioOn,
    radioOff => l10n.tripLogRadioOff,
    missed => l10n.tripLogMissed,
    started => l10n.tripLogStarted,
    ended => l10n.tripLogEnded,
  };
}

/// The kinds of line the log can be narrowed to.
enum TripLogFilter {
  all,
  sent,
  received,
  note,
  deadZone,
  radio,
  missed,
  trip;

  bool admits(TripLogKind kind) => switch (this) {
    all => true,
    sent => kind == TripLogKind.sent,
    received => kind == TripLogKind.received,
    note => kind == TripLogKind.note,
    deadZone => kind == TripLogKind.deadZone,
    radio => kind == TripLogKind.radioOn || kind == TripLogKind.radioOff,
    missed => kind == TripLogKind.missed,
    trip => kind == TripLogKind.started || kind == TripLogKind.ended,
  };

  String label(AppLocalizations l10n) => switch (this) {
    all => l10n.filterAll,
    sent => l10n.tripLogSent,
    received => l10n.tripLogReceived,
    note => l10n.tripLogNote,
    deadZone => l10n.tripLogDeadZone,
    radio => l10n.tripFilterRadio,
    missed => l10n.tripLogMissed,
    trip => l10n.homeTrip,
  };
}

/// One line of the trip log.
final class TripLogEntry {
  const TripLogEntry({
    required this.at,
    required this.kind,
    this.text = '',
    this.who,
    this.position,
  });

  final DateTime at;
  final TripLogKind kind;

  /// The message, the note, or the trip's name; empty when there is none.
  final String text;

  /// Who a received message is from.
  final String? who;

  /// Where a note was written, when the person added it.
  final LatLng? position;

  Map<String, Object?> _stored() => {
    't': at.millisecondsSinceEpoch,
    'k': kind.id,
    if (text.isNotEmpty) 'x': text,
    'w': ?who,
    'la': ?position?.latitude,
    'lo': ?position?.longitude,
  };

  static TripLogEntry? _read(Object? stored) {
    if (stored case {'t': final int at, 'k': final Object kindId}) {
      final kind = TripLogKind.byId(kindId);
      if (kind == null) return null;
      final lat = stored['la'], lon = stored['lo'];
      return TripLogEntry(
        at: DateTime.fromMillisecondsSinceEpoch(at),
        kind: kind,
        text: stored['x'] is String ? stored['x']! as String : '',
        who: stored['w'] is String ? stored['w']! as String : null,
        position: lat is num && lon is num
            ? LatLng(lat.toDouble(), lon.toDouble())
            : null,
      );
    }
    return null;
  }
}

/// The log as stored text, and back. The newest line is first.
String encodeTripLog(List<TripLogEntry> entries) =>
    jsonEncode([for (final e in entries) e._stored()]);

List<TripLogEntry> decodeTripLog(String? raw) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  return [
    if (stored is List)
      for (final entry in stored) ?TripLogEntry._read(entry),
  ];
}

/// [entries] with [entry] added at the top, cut to [maxTripLogEntries].
List<TripLogEntry> withTripLogEntry(
  List<TripLogEntry> entries,
  TripLogEntry entry,
) => [entry, ...entries].take(maxTripLogEntries).toList();

/// The lines of [entries] that [filter] lets through and that hold every
/// word of [query], in their text, their sender or what kind they are.
List<TripLogEntry> findTripLog(
  List<TripLogEntry> entries,
  String query,
  TripLogFilter filter,
  AppLocalizations l10n,
) {
  final words = foldText(query).split(' ').where((w) => w.isNotEmpty);
  return [
    for (final e in entries)
      if (filter.admits(e.kind) &&
          words.every(
            foldText('${e.kind.label(l10n)} ${e.who ?? ''} ${e.text}').contains,
          ))
        e,
  ];
}

/// A place the person marked as having no coverage.
typedef TripDeadZone = ({LatLng position, String text, DateTime at});

/// The dead zones in [entries] that have a position, the newest first.
List<TripDeadZone> deadZonesIn(List<TripLogEntry> entries) => [
  for (final e in entries)
    if (e.kind == TripLogKind.deadZone)
      if (e.position case final position?)
        (position: position, text: e.text, at: e.at),
];

/// The trip as a file for other tools: the plan, who is on it, and the log.
/// It holds positions and the roster's public keys.
String tripExportJson({
  required TripPlan plan,
  required SafetyState safety,
  required Map<String, String> names,
  required List<TripLogEntry> entries,
  required DateTime now,
}) => const JsonEncoder.withIndent('  ').convert({
  'schema': tripExportSchema,
  'kind': 'trip-log',
  'exportedAt': now.toUtc().toIso8601String(),
  'plan': {
    'name': plan.name,
    'startedAt': plan.startedAt?.toUtc().toIso8601String(),
    'checkInEveryMinutes': plan.every?.inMinutes,
    'quietLimitMinutes': safety.quietLimit?.inMinutes,
    'roster': [
      for (final key in safety.tripContacts)
        {'publicKey': key, 'name': names[key]},
    ],
  },
  'entries': [
    for (final e in entries)
      {
        'at': e.at.toUtc().toIso8601String(),
        'type': e.kind.id,
        'text': e.text,
        'who': ?e.who,
        'latitude': ?e.position?.latitude,
        'longitude': ?e.position?.longitude,
      },
  ],
});

// Readiness

/// Something to look at before a trip starts.
enum TripCheckKind {
  /// Nobody on the roster can be written to. A trip can't start like this.
  nobodyToReach(blocker: true),
  radioOff,
  batteryUnknown,
  batteryLow,

  /// Someone on the roster is no longer one of the radio's contacts.
  contactGone,

  /// The radio knows no route to someone, so the first message floods.
  noPath,
  notificationsOff,

  /// Check-ins carry a position, and there is none to send.
  noPosition,

  /// No map on this device has the place where the person is.
  noOfflineMap,

  /// The battery saver may stop the app in the background.
  backgroundLimited;

  const TripCheckKind({this.blocker = false});

  /// Whether the trip can't start until this is put right.
  final bool blocker;
}

/// One finding of the readiness checks.
final class TripCheck {
  const TripCheck(this.kind, {this.names = const [], this.percent});

  final TripCheckKind kind;

  /// Who it is about, for the findings about people.
  final List<String> names;

  /// The battery's charge, for [TripCheckKind.batteryLow].
  final int? percent;

  bool get blocker => kind.blocker;

  @override
  bool operator ==(Object other) =>
      other is TripCheck &&
      other.kind == kind &&
      other.percent == percent &&
      other.names.join('\n') == names.join('\n');

  @override
  int get hashCode => Object.hash(kind, percent, names.join('\n'));

  @override
  String toString() => 'TripCheck(${kind.name}, $names, $percent)';
}

/// Someone on the roster, as the radio knows them now.
typedef TripRosterContact = ({String key, String name, bool hasPath});

/// Looks over what a trip needs and returns what is wrong, the blocker
/// first. An empty list means ready.
///
/// [roster] are the trip contacts' keys and [contacts] the ones of them the
/// radio still has. [batteryPercent] is null when the radio didn't say.
List<TripCheck> tripReadiness({
  required List<String> roster,
  required List<TripRosterContact> contacts,
  required bool connected,
  required int? batteryPercent,
  required bool notificationsAllowed,
  required bool hasPosition,
  bool hasOfflineMap = true,
  bool mayRunInBackground = true,
}) {
  final known = {for (final c in contacts) c.key: c};
  final here = [for (final key in roster) ?known[key]];
  final gone = [
    for (final key in roster)
      if (!known.containsKey(key)) shortTripKey(key),
  ];
  final noPath = [
    for (final c in here)
      if (!c.hasPath) c.name,
  ];
  return [
    if (here.isEmpty) const TripCheck(TripCheckKind.nobodyToReach),
    if (!connected)
      const TripCheck(TripCheckKind.radioOff)
    else if (batteryPercent == null)
      const TripCheck(TripCheckKind.batteryUnknown)
    else if (batteryPercent < tripLowBatteryPercent)
      TripCheck(TripCheckKind.batteryLow, percent: batteryPercent),
    if (gone.isNotEmpty) TripCheck(TripCheckKind.contactGone, names: gone),
    if (noPath.isNotEmpty) TripCheck(TripCheckKind.noPath, names: noPath),
    if (!notificationsAllowed) const TripCheck(TripCheckKind.notificationsOff),
    if (!hasPosition) const TripCheck(TripCheckKind.noPosition),
    if (!mayRunInBackground) const TripCheck(TripCheckKind.backgroundLimited),
    if (!hasOfflineMap) const TripCheck(TripCheckKind.noOfflineMap),
  ];
}

/// The start of a public key, for someone whose name isn't known.
String shortTripKey(String key) => key.length <= 8 ? key : key.substring(0, 8);

// Roster

/// One person on the roster and how long they have been quiet.
final class TripRosterPerson {
  const TripRosterPerson({
    required this.key,
    required this.name,
    required this.onRadio,
    this.lastHeard,
    this.overdue = false,
  });

  final String key;

  /// Their contact name, or the start of their key once they are gone.
  final String name;

  /// Whether the radio still has them as a contact.
  final bool onRadio;

  /// When a direct message or an advert last came from them.
  final DateTime? lastHeard;

  /// Whether they have been quiet for longer than the quiet limit.
  final bool overdue;

  /// Whole minutes since [lastHeard], or null when never heard.
  int? minutesQuiet(DateTime now) {
    final heard = lastHeard;
    if (heard == null) return null;
    final minutes = now.difference(heard).inMinutes;
    return minutes < 0 ? 0 : minutes;
  }
}

/// The latest of the times someone was heard, leaving out ones the sender's
/// wrong clock put in the future.
DateTime? latestHeard(Iterable<DateTime?> times, DateTime now) {
  DateTime? latest;
  for (final t in times) {
    if (t == null || t.isAfter(now.add(const Duration(minutes: 5)))) continue;
    if (latest == null || t.isAfter(latest)) latest = t;
  }
  return latest;
}

/// The roster with how long each person has been quiet.
///
/// Someone is overdue when a [quietLimit] is set and nothing came from them
/// for that long, counted from [since] (when the trip started) if they were
/// last heard before it. Before a trip starts only people heard at some time
/// can be overdue.
List<TripRosterPerson> tripRoster({
  required List<String> roster,
  required List<Contact> contacts,
  required Map<String, DateTime> heard,
  required Map<String, DateTime> lastMessage,
  required DateTime now,
  Duration? quietLimit,
  DateTime? since,
}) {
  final known = {for (final c in contacts) c.publicKey: c};
  return [
    for (final key in roster)
      () {
        final contact = known[key];
        final advert = contact == null || contact.lastAdvert <= 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(contact.lastAdvert * 1000);
        final last = latestHeard([lastMessage[key], heard[key], advert], now);
        final quietFrom =
            since != null && (last == null || last.isBefore(since))
            ? since
            : last;
        return TripRosterPerson(
          key: key,
          name: contact?.name ?? shortTripKey(key),
          onRadio: contact != null,
          lastHeard: last,
          overdue:
              quietLimit != null &&
              quietFrom != null &&
              now.difference(quietFrom) >= quietLimit,
        );
      }(),
  ];
}

// Storage

String _planSetting(String radioKey) => 'trip_plan:$radioKey';
String _logSetting(String radioKey) => 'trip_log:$radioKey';

/// Keeps one radio's trip plan and log, as JSON in the settings.
class TripStore {
  TripStore(this._store, this._radioKey);

  final MeshStore _store;
  final String _radioKey;

  Future<TripPlan> plan() async =>
      TripPlan.decode(await _store.setting(_planSetting(_radioKey)));

  /// Changes the plan from what it is now, in one step.
  Future<void> changePlan(TripPlan Function(TripPlan plan) change) =>
      _store.changeSetting(
        _planSetting(_radioKey),
        (raw) => change(TripPlan.decode(raw)).encode(),
      );

  Future<List<TripLogEntry>> log() async =>
      decodeTripLog(await _store.setting(_logSetting(_radioKey)));

  /// Adds a line at the top of the log; the oldest beyond
  /// [maxTripLogEntries] are dropped.
  Future<void> add(TripLogEntry entry) => _store.changeSetting(
    _logSetting(_radioKey),
    (raw) => encodeTripLog(withTripLogEntry(decodeTripLog(raw), entry)),
  );

  /// Empties the log. The plan stays.
  Future<void> clearLog() => _store.removeSetting(_logSetting(_radioKey));
}

final tripStoreProvider = Provider.family<TripStore, String>(
  (ref, radioKey) => TripStore(ref.watch(storeProvider), radioKey),
);

/// A radio's trip plan, as it changes.
final tripPlanProvider = StreamProvider.family<TripPlan, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_planSetting(radioKey))
      .map((settings) => TripPlan.decode(settings[''])),
);

/// A radio's trip log, the newest line first.
final tripLogProvider = StreamProvider.family<List<TripLogEntry>, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_logSetting(radioKey))
      .map((settings) => decodeTripLog(settings[''])),
);

/// The places marked as dead zones on the trips made with the radio whose
/// chats are showing, for the map. Empty without a radio.
final tripDeadZonesProvider = Provider<List<TripDeadZone>>((ref) {
  final radioKey = ref.watch(radioKeyProvider);
  if (radioKey == null || ref.watch(coverModeProvider)) return const [];
  return deadZonesIn(ref.watch(tripLogProvider(radioKey)).value ?? const []);
});

// What the trip page reads

/// The time, again every half minute, so "12 min ago" stays true while the
/// page is open.
final tripNowProvider = StreamProvider.autoDispose<DateTime>((ref) async* {
  final clock = ref.watch(safetyClockProvider);
  yield clock();
  yield* Stream.periodic(const Duration(seconds: 30), (_) => clock());
});

/// The newest message that one person wrote themself, or null.
final tripLastMessageProvider = StreamProvider.autoDispose
    .family<Message?, ({String radioKey, String key})>(
      (ref, who) => ref
          .watch(storeProvider)
          .watchThread(who.radioKey, Threads.direct(who.key), newest: 30)
          .map(
            (thread) => thread
                .where((m) => !m.outgoing && !isAutomated(m.body))
                .lastOrNull,
          ),
    );

final _heardTimesProvider = StreamProvider.autoDispose
    .family<Map<String, DateTime>, String>(
      (ref, radioKey) => ref.watch(storeProvider).watchHeardTimes(radioKey),
    );

/// The roster of the trip on [radioKey], with how long each has been quiet.
final tripRosterProvider = Provider.autoDispose
    .family<List<TripRosterPerson>, String>((ref, radioKey) {
      final safety = ref.watch(safetyProvider).value ?? const SafetyState();
      final now =
          ref.watch(tripNowProvider).value ?? ref.watch(safetyClockProvider)();
      return tripRoster(
        roster: safety.tripContacts,
        contacts: ref.watch(contactsProvider(radioKey)).value ?? const [],
        heard: ref.watch(_heardTimesProvider(radioKey)).value ?? const {},
        lastMessage: {
          for (final key in safety.tripContacts)
            if (ref
                    .watch(
                      tripLastMessageProvider((radioKey: radioKey, key: key)),
                    )
                    .value
                case final m?)
              key: DateTime.fromMillisecondsSinceEpoch(m.storedAt),
        },
        now: now,
        quietLimit: safety.quietLimit,
        since: ref.watch(tripPlanProvider(radioKey)).value?.startedAt,
      );
    });

/// The safety settings, waited for only when they aren't loaded yet.
Future<SafetyState> loadedSafety(Ref ref) async =>
    ref.read(safetyProvider).value ?? await ref.read(safetyProvider.future);

/// Reads the connected radio's battery, 0 to 100, or null when it doesn't
/// say. Tests replace this.
final tripBatteryProvider = Provider<Future<int?> Function()>(
  (ref) => () async {
    final state = ref.read(connectionProvider);
    if (state is! Connected) return null;
    try {
      final reply = await state.sync.batteryAndStorage().timeout(
        const Duration(seconds: 5),
      );
      final key = state.radio.key;
      return batteryPercent(
        reply.millivolts / 1000,
        BatteryChemistry.tryFrom(
          await ref.read(storeProvider).setting(ownBatteryTypeSetting(key)),
        ),
      );
    } on Object {
      return null;
    }
  },
);

/// Where the person is, for a note: the phone's position, else the one the
/// radio advertises. Tests replace this.
final tripPositionProvider = Provider<Future<LatLng?> Function()>(
  (ref) => () async {
    try {
      final here = await ref
          .read(phonePositionProvider)()
          .timeout(const Duration(seconds: 15));
      if (here != null) return here;
    } on Object {
      // Fall back to the radio's position below.
    }
    return _radioPosition(ref);
  },
);

/// Whether there is a position to send, without asking for permission.
/// Tests replace this.
final tripHasPositionProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    if (_radioPosition(ref) != null) return true;
    try {
      return await ref
              .read(allowedPhonePositionProvider)()
              .timeout(const Duration(seconds: 8)) !=
          null;
    } on Object {
      return false;
    }
  },
);

LatLng? _radioPosition(Ref ref) {
  final state = ref.read(connectionProvider);
  if (state is! Connected) return null;
  final self = state.radio.self;
  final lat = self.latitude, lon = self.longitude;
  return lat == null || lon == null ? null : LatLng(lat, lon);
}

/// Runs the readiness checks for the trip on a radio, once, as things are
/// now.
final tripReadinessCheckProvider =
    Provider.family<Future<List<TripCheck>> Function(), String>(
      (ref, radioKey) => () async {
        final safety = await loadedSafety(ref);
        final contacts = await ref.read(storeProvider).contacts(radioKey);
        final connected = ref.read(connectionProvider) is Connected;
        final battery = connected
            ? await ref.read(tripBatteryProvider)()
            : null;
        final allowed = await ref.read(notificationsAllowedProvider.future);
        final hasPosition = await ref.read(tripHasPositionProvider)();
        final map = await ref.read(offlineMapProvider)(await _placeNow(ref));
        final limited = await _isLimited(ref);
        return tripReadiness(
          roster: safety.tripContacts,
          contacts: [
            for (final c in contacts)
              (
                key: c.publicKey,
                name: c.name,
                hasPath: c.outPathLength != pathUnknown,
              ),
          ],
          connected: connected,
          batteryPercent: battery,
          notificationsAllowed: allowed,
          hasPosition: hasPosition,
          // What can't be told is no reason to worry anyone.
          hasOfflineMap: map ?? true,
          mayRunInBackground: !limited,
        );
      },
    );

/// Where the phone is when that's allowed, or else where the radio is.
Future<LatLng?> _placeNow(Ref ref) async {
  try {
    final here = await ref
        .read(allowedPhonePositionProvider)()
        .timeout(const Duration(seconds: 8));
    if (here != null) return here;
  } on Object {
    // The radio's, then.
  }
  return _radioPosition(ref);
}

/// Whether the battery saver may stop the app, asked anew.
Future<bool> _isLimited(Ref ref) async {
  try {
    return await ref.refresh(batteryRestrictedProvider.future);
  } on Object {
    return false;
  }
}

/// What the readiness checks found for the trip on [radioKey]. They run
/// again when the roster, the contacts or the connection change, and when
/// this is refreshed.
final tripReadinessProvider = FutureProvider.autoDispose
    .family<List<TripCheck>, String>((ref, radioKey) {
      // Watched before anything is waited for: afterwards it is too late.
      ref.watch(safetyProvider.select((s) => s.value?.tripContacts.join()));
      ref.watch(contactsProvider(radioKey));
      ref.watch(connectionProvider.select((s) => s is Connected));
      return ref.watch(tripReadinessCheckProvider(radioKey))();
    });

/// Saves the exported trip file. Returns false when the person cancelled.
/// Tests replace this.
final tripFileSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              await FilePicker.saveFile(
                fileName: name,
                bytes: bytes,
                dialogTitle: ref.read(appL10nProvider).pdevSaveFile,
              ) !=
              null,
    );

// Doing things

final tripControllerProvider = Provider.family<TripController, String>(
  TripController.new,
);

/// Starts and ends a radio's trip and writes in its log.
class TripController {
  TripController(this._ref, this._radioKey);

  final Ref _ref;
  final String _radioKey;

  TripStore get _trips => _ref.read(tripStoreProvider(_radioKey));
  DateTime _now() => _ref.read(safetyClockProvider)();

  Future<void> setName(String name) =>
      _trips.changePlan((plan) => plan.copyWith(name: cleanTripName(name)));

  /// How often to check in on the trip; null for no timer. While the trip
  /// is going on the check-in timer follows straight away.
  Future<void> setEvery(Duration? every) async {
    await loadedSafety(_ref);
    await _trips.changePlan((plan) => plan.copyWith(every: every));
    if (!(await _trips.plan()).started) return;
    final safety = _ref.read(safetyProvider.notifier);
    await (every == null ? safety.stopTimer() : safety.startTimer(every));
  }

  /// Starts the trip, and the check-in timer when the plan has one. The
  /// readiness checks are the caller's to run first.
  Future<void> start() async {
    if (_ref.read(demoModeProvider)) {
      throw SafetyException(_ref.read(appL10nProvider).demoNoSafety);
    }
    await loadedSafety(_ref);
    final plan = await _trips.plan();
    if (plan.started) return;
    final now = _now();
    // First: a trip whose timer was refused must not look like one that is
    // being watched over.
    if (plan.every case final every?) {
      await _ref.read(safetyProvider.notifier).startTimer(every);
    }
    await _trips.changePlan((plan) => plan.copyWith(startedAt: now));
    await _trips.add(
      TripLogEntry(at: now, kind: TripLogKind.started, text: plan.name),
    );
  }

  /// Ends the trip and stops the check-in timer.
  Future<void> end() async {
    final safety = await loadedSafety(_ref);
    final plan = await _trips.plan();
    if (!plan.started) return;
    await _trips.changePlan((plan) => plan.copyWith(startedAt: null));
    await _trips.add(
      TripLogEntry(at: _now(), kind: TripLogKind.ended, text: plan.name),
    );
    if (safety.every != null) {
      await _ref.read(safetyProvider.notifier).stopTimer();
    }
  }

  /// Writes a note in the log, or with [deadZone] marks a place without
  /// coverage. Nothing is sent.
  Future<void> addNote(String text, {bool deadZone = false, LatLng? position}) {
    final letters = text.trim().runes.toList();
    return _trips.add(
      TripLogEntry(
        at: _now(),
        kind: deadZone ? TripLogKind.deadZone : TripLogKind.note,
        text: String.fromCharCodes(letters.take(maxTripNoteLength)),
        position: position,
      ),
    );
  }

  Future<void> clearLog() => _trips.clearLog();

  /// The plan and the log as a JSON file.
  Future<String> export() async {
    final store = _ref.read(storeProvider);
    return tripExportJson(
      plan: await _trips.plan(),
      safety: await loadedSafety(_ref),
      names: {
        for (final c in await store.contacts(_radioKey)) c.publicKey: c.name,
      },
      entries: await _trips.log(),
      now: _now(),
    );
  }
}

/// Writes in the log what happens while a trip is going on: check-ins sent
/// and missed, messages from the roster, and the radio coming and going.
final tripRecorderProvider = Provider<void>((ref) {
  StreamSubscription<Message>? incoming;

  Future<void> record(
    String? radioKey,
    TripLogKind kind, {
    String text = '',
    String? who,
  }) async {
    if (radioKey == null) return;
    final at = ref.read(safetyClockProvider)();
    try {
      final trips = ref.read(tripStoreProvider(radioKey));
      if (!(await trips.plan()).started) return;
      await trips.add(TripLogEntry(at: at, kind: kind, text: text, who: who));
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('trip log: $e');
    }
  }

  Future<void> heard(Message m) async {
    if (m.outgoing || m.kind != MessageKind.direct) return;
    if (m.textType == TextType.cliData.value) return;
    final key = m.thread.substring(2);
    final roster = ref.read(safetyProvider).value?.tripContacts ?? const [];
    if (!roster.contains(key)) return;
    String? name;
    try {
      name = (await ref.read(storeProvider).contact(m.radioKey, key))?.name;
    } on Object {
      name = null;
    }
    await record(
      m.radioKey,
      TripLogKind.received,
      text: m.body,
      who: name ?? shortTripKey(key),
    );
  }

  void listenTo(RadioConnectionState state) {
    unawaited(incoming?.cancel());
    incoming = state is Connected
        ? state.sync.incoming.listen((m) => unawaited(heard(m)))
        : null;
  }

  String? keyOf(RadioConnectionState? state) =>
      state is Connected ? state.radio.key : null;

  // What the radio had kept was received too, when it came.
  final collected = ref.read(collectedProvider).stream.listen((from) {
    if (from.radioKey != ref.read(radioKeyProvider)) return;
    for (final m in from.messages) {
      unawaited(heard(m));
    }
  });

  ref.onDispose(() {
    unawaited(incoming?.cancel());
    unawaited(collected.cancel());
  });
  listenTo(ref.read(connectionProvider));
  ref.listen(connectionProvider, (before, now) {
    listenTo(now);
    final was = keyOf(before), isNow = keyOf(now);
    if (was == isNow) return;
    if (was != null) unawaited(record(was, TripLogKind.radioOff));
    if (isNow != null) unawaited(record(isNow, TripLogKind.radioOn));
  });
  ref.listen(safetyProvider, (before, now) {
    final was = before?.value, isNow = now.value;
    if (was == null || isNow == null) return;
    final radioKey = ref.read(radioKeyProvider);
    final sent = isNow.lastRecord;
    if (sent != null && sent.at != was.lastRecord?.at) {
      unawaited(record(radioKey, TripLogKind.sent, text: sent.text));
    }
    // The timer stopping by itself is how a missed check-in shows.
    if (was.due != null && isNow.due == null && isNow.every != null) {
      unawaited(record(radioKey, TripLogKind.missed));
    }
  });
});
