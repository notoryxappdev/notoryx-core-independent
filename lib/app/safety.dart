/// SOS and check-ins: a one-tap call for help or "I'm OK" with a position,
/// and an optional timer that reminds the person to check in and, if they
/// don't, tells their chosen chat.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'automated_text.dart';
import 'check_in_alarm.dart';
import 'collected.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'heard_twice.dart';
import 'language.dart';
import '../l10n/l10n.dart';
import 'network_scan.dart' show networkScanProvider;
import 'notifications.dart';
import 'position.dart';
import 'post_signing.dart';
import 'quiet_call.dart';
import 'radios.dart';
import 'safety_chats.dart';
import 'safety_radios.dart';

// Setting keys.
const safetyTargetSetting = 'safety_target';

/// The key and name of the main chat's channel, as JSON, with the place that
/// [safetyTargetSetting] says. Versions before 61 didn't store it.
const safetyTargetChannelSetting = 'safety_target_channel';
const checkInEverySetting = 'checkin_every_min';
const checkInDueSetting = 'checkin_due';
const checkInAlertSetting = 'checkin_alert';
const checkInLastSetting = 'checkin_last';
const sosSinceSetting = 'sos_since';
const sosLastSetting = 'sos_last';
const sosSendsSetting = 'sos_sends';
const sosAnsweredSetting = 'sos_answered';
const tripContactsSetting = 'trip_contacts';
const checkInRecordSetting = 'checkin_record';
const quietLimitSetting = 'trip_quiet_min';

/// What radio [radioKey] still has to send again, since it may have gone
/// out on another network. JSON, by [SafetyCall].
String safetyAgainSetting(String radioKey) => 'safety_again:$radioKey';

/// What can't wait for a network scan to put the radio back.
enum SafetyCall {
  missed,
  checkIn,
  sos,

  /// A call for help that isn't repeated.
  once,
  allClear,
}

/// How long to wait for that before sending anyway.
final goHomeLimitProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 10),
);

/// How many people can be trip contacts.
const maxTripContacts = 6;

/// The quiet times offered before warning about a trip contact.
const quietChoices = [
  Duration(hours: 1),
  Duration(hours: 2),
  Duration(hours: 4),
  Duration(hours: 8),
  Duration(hours: 12),
  Duration(hours: 24),
];

/// What a check-in says.
enum CheckInKind {
  ok("I'm OK"),
  atCamp('At camp'),
  delayed('Delayed'),
  headingBack('Heading back');

  const CheckInKind(this.label);

  /// The words sent over the air. Kept in English so every app reads them.
  final String label;

  /// The button's words in the app's language.
  String shown(AppLocalizations l10n) => switch (this) {
    ok => l10n.checkInOk,
    atCamp => l10n.checkInAtCamp,
    delayed => l10n.checkInDelayed,
    headingBack => l10n.checkInHeadingBack,
  };
}

/// Who gets calls for help: the main chat with its key, the name of its
/// channel, and the keys of the trip contacts.
typedef SafetyList = ({String? main, String? name, List<String> trip});

/// Whether [a] and [b] are the same people and channels.
bool sameList(SafetyList a, SafetyList b) =>
    (a.main == null ? null : whoIs(a.main!)) ==
        (b.main == null ? null : whoIs(b.main!)) &&
    setEquals(a.trip.toSet(), b.trip.toSet());

/// Every chat of [list], each once.
List<String> chatsOf(SafetyList list) =>
    eachOnce([?list.main, for (final key in list.trip) Threads.direct(key)]);

/// One recipient of a check-in, and the stored message sent to them (null
/// when the radio refused it). The chat is as in `safety_chats.dart`.
typedef CheckInSend = ({String thread, int? messageId});

/// The latest check-in: what it said, when, and to whom.
final class CheckInRecord {
  const CheckInRecord({
    required this.kind,
    required this.at,
    required this.text,
    required this.sends,
  });

  final CheckInKind kind;
  final DateTime at;
  final String text;
  final List<CheckInSend> sends;

  String toJson() => jsonEncode({
    'kind': kind.name,
    'at': at.millisecondsSinceEpoch,
    'text': text,
    'sends': [
      for (final s in sends) {'thread': s.thread, 'id': s.messageId},
    ],
  });

  static CheckInRecord? fromJson(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return CheckInRecord(
        kind: CheckInKind.values.byName(json['kind']! as String),
        at: DateTime.fromMillisecondsSinceEpoch(json['at']! as int),
        text: json['text']! as String,
        sends: [
          for (final s
              in (json['sends']! as List<Object?>).cast<Map<String, Object?>>())
            (thread: s['thread']! as String, messageId: s['id'] as int?),
        ],
      );
    } on Object {
      return null;
    }
  }
}

/// The intervals offered for check-ins.
const checkInChoices = [
  Duration(minutes: 30),
  Duration(hours: 1),
  Duration(hours: 2),
  Duration(hours: 4),
  Duration(hours: 8),
];

/// What the person has set up, where the check-in timer stands, and
/// whether an SOS is going on.
final class SafetyState {
  const SafetyState({
    this.target,
    this.targetKey,
    this.targetName,
    this.every,
    this.due,
    this.lastCheckIn,
    this.alertOnMiss = true,
    this.sosSince,
    this.sosLastSent,
    this.sosSends = 0,
    this.sosAnsweredBy,
    this.tripContacts = const [],
    this.lastRecord,
    this.quietLimit,
  });

  /// Up to [maxTripContacts] people (public keys, hex) who also get every
  /// check-in and SOS.
  final List<String> tripContacts;

  /// The latest check-in and who it went to.
  final CheckInRecord? lastRecord;

  /// How long a trip contact can stay quiet before a warning; null for
  /// never.
  final Duration? quietLimit;

  /// Every chat a check-in or SOS goes to: the main chat, then the trip
  /// contacts, each once.
  List<String> get recipients =>
      {?target, for (final key in tripContacts) Threads.direct(key)}.toList();

  /// The chat SOS and check-ins go to: a thread such as `c:0` or `d:<key>`.
  final String? target;

  /// The key of that channel, in hex, and its name. By the key it is found
  /// again when the radio has it in another place. Null for a person, and
  /// while the channel isn't known.
  final String? targetKey;
  final String? targetName;

  /// Who gets everything, with the key of the channel.
  SafetyList get list => (
    main: switch (target) {
      final thread? => pinnedChat(thread, targetKey),
      null => null,
    },
    name: targetName,
    trip: tripContacts,
  );

  /// [recipients] as a call for help needs them, see `safety_chats.dart`.
  List<String> get chats => chatsOf(list);

  /// How often a check-in is expected; null when the timer is off.
  final Duration? every;

  /// When the next check-in is due.
  final DateTime? due;
  final DateTime? lastCheckIn;

  /// Whether a missed check-in is sent to [target] after the grace period.
  final bool alertOnMiss;

  /// When the SOS going on now was first sent; null when there is none.
  final DateTime? sosSince;

  /// When it was last sent, and how many times so far.
  final DateTime? sosLastSent;
  final int sosSends;

  /// Who answered it. Once someone has, it stops repeating.
  final String? sosAnsweredBy;

  bool get timerOn => every != null && due != null;
  bool get sosActive => sosSince != null;

  /// Whether the SOS still repeats.
  bool get sosRepeating => sosActive && sosAnsweredBy == null;

  SafetyState copyWith({
    Object? target = _keep,
    Object? targetKey = _keep,
    Object? targetName = _keep,
    Object? every = _keep,
    Object? due = _keep,
    Object? lastCheckIn = _keep,
    bool? alertOnMiss,
    Object? sosSince = _keep,
    Object? sosLastSent = _keep,
    int? sosSends,
    Object? sosAnsweredBy = _keep,
    List<String>? tripContacts,
    Object? lastRecord = _keep,
    Object? quietLimit = _keep,
  }) => SafetyState(
    tripContacts: tripContacts ?? this.tripContacts,
    lastRecord: lastRecord == _keep
        ? this.lastRecord
        : lastRecord as CheckInRecord?,
    quietLimit: quietLimit == _keep ? this.quietLimit : quietLimit as Duration?,
    target: target == _keep ? this.target : target as String?,
    targetKey: targetKey == _keep ? this.targetKey : targetKey as String?,
    targetName: targetName == _keep ? this.targetName : targetName as String?,
    every: every == _keep ? this.every : every as Duration?,
    due: due == _keep ? this.due : due as DateTime?,
    lastCheckIn: lastCheckIn == _keep
        ? this.lastCheckIn
        : lastCheckIn as DateTime?,
    alertOnMiss: alertOnMiss ?? this.alertOnMiss,
    sosSince: sosSince == _keep ? this.sosSince : sosSince as DateTime?,
    sosLastSent: sosLastSent == _keep
        ? this.sosLastSent
        : sosLastSent as DateTime?,
    sosSends: sosSends ?? this.sosSends,
    sosAnsweredBy: sosAnsweredBy == _keep
        ? this.sosAnsweredBy
        : sosAnsweredBy as String?,
  );
}

/// Whether this phone is calling for help right now. An SOS only counts as
/// going on once it has gone out, and finding the position comes first; an
/// attempt that failed is still a person in need. Everything automatic keeps
/// still meanwhile. It is in memory only and never holds up a call itself.
final class CallingForHelp {
  int _under = 0;
  int _sending = 0;

  /// Whether a call, a check-in or an all clear is being made right now. It
  /// must stay on the radio it began on. Unlike [isOn] this ends with it,
  /// whether it went out or not.
  bool get underWay => _under > 0 || _sending > 0;

  /// Runs [send], something other than a call for help.
  Future<T> sending<T>(Future<T> Function() send) async {
    _sending++;
    try {
      return await send();
    } finally {
      _sending--;
    }
  }

  final _failedAt = <SafetyCall, DateTime>{};

  /// How often it was ended, so a call that fails after that isn't kept.
  int _ended = 0;

  bool isOn(DateTime now) {
    return _under > 0 ||
        _failedAt.values.any((t) => now.difference(t).abs() < callFailedHold);
  }

  /// Runs [call], which counts from its first moment.
  Future<T> during<T>(
    SafetyCall kind,
    DateTime Function() clock,
    Future<T> Function() call,
  ) {
    _under++;
    final ended = _ended;
    return () async {
      try {
        final result = await call();
        _failedAt.remove(kind);
        return result;
      } on CallTakenBack {
        rethrow; // nobody needs help any more
      } on Object {
        if (ended == _ended) _failedAt[kind] = clock();
        rethrow;
      } finally {
        _under--;
      }
    }();
  }

  /// The person is ending the SOS. A round of it that is still being
  /// prepared must not go out behind the "I'm safe".
  void ending() => _ended++;

  /// The person ended the SOS.
  void end() {
    _ended++;
    _failedAt.clear();
  }
}

/// How long everything automatic keeps still after a call that failed.
const callFailedHold = Duration(minutes: 10);

final callingForHelpProvider = Provider<CallingForHelp>(
  (ref) => CallingForHelp(),
);

/// Marks a [SafetyState.copyWith] field as unchanged, so null can clear one.
const _keep = Object();

/// The clock the timers run on. Tests replace it.
final safetyClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// How long after the reminder a missed check-in is sent to the chat.
final checkInGraceProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 15),
);

/// How often an unanswered SOS is sent again.
final sosRepeatProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 5),
);

final safetyProvider = AsyncNotifierProvider<Safety, SafetyState>(Safety.new);

/// The stored messages a check-in sent, as their delivery status changes.
/// Keyed by the ids joined with commas, since lists compare by identity.
final checkInMessagesProvider = StreamProvider.family<List<Message>, String>(
  (ref, ids) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchMessagesById([
      for (final id in ids.split(',')) ?int.tryParse(id),
    ]),
  ),
);

/// Why something couldn't be sent.
final class SafetyException implements Exception {
  const SafetyException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A call for help that was stopped or ended while it was being prepared.
/// Nothing of it went out.
final class CallTakenBack implements SafetyException {
  const CallTakenBack(this.message);

  @override
  final String message;

  @override
  String toString() => message;
}

class Safety extends AsyncNotifier<SafetyState> {
  MeshStore get _store => ref.read(storeProvider);
  DateTime _now() => ref.read(safetyClockProvider)();

  @override
  Future<SafetyState> build() async {
    final store = ref.read(storeProvider);
    final minutes = int.tryParse(
      await store.setting(checkInEverySetting) ?? '',
    );
    DateTime? at(String? v) {
      final ms = int.tryParse(v ?? '');
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    }

    final target = await store.setting(safetyTargetSetting);
    final channel = await _savedChannel(target);
    return SafetyState(
      target: target,
      targetKey: channel?.key,
      targetName: channel?.name,
      every: minutes == null || minutes <= 0
          ? null
          : Duration(minutes: minutes),
      due: at(await store.setting(checkInDueSetting)),
      lastCheckIn: at(await store.setting(checkInLastSetting)),
      alertOnMiss: await store.setting(checkInAlertSetting) != '0',
      sosSince: at(await store.setting(sosSinceSetting)),
      sosLastSent: at(await store.setting(sosLastSetting)),
      sosSends: int.tryParse(await store.setting(sosSendsSetting) ?? '') ?? 0,
      sosAnsweredBy: await store.setting(sosAnsweredSetting),
      tripContacts: _keys(await store.setting(tripContactsSetting)),
      lastRecord: CheckInRecord.fromJson(
        await store.setting(checkInRecordSetting),
      ),
      quietLimit: switch (int.tryParse(
        await store.setting(quietLimitSetting) ?? '',
      )) {
        final m? when m > 0 => Duration(minutes: m),
        _ => null,
      },
    );
  }

  /// The channel that [target] was chosen for. Kept without one, as by an
  /// earlier version, it is looked up once.
  Future<NamedChannel?> _savedChannel(String? target) async {
    if (target == null || !target.startsWith('c:')) return null;
    try {
      final raw = await _store.setting(safetyTargetChannelSetting);
      if (raw != null) {
        final json = jsonDecode(raw) as Map<String, Object?>;
        if (json
            case {
              'thread': final String thread,
              'key': final String key,
              'name': final String name,
            }
            when thread == target) {
          return (key: key, name: name);
        }
      }
    } on FormatException {
      // As if there was none.
    }
    try {
      final radioKey = await radioInUseOrLast(ref);
      if (radioKey == null) return null;
      final channel = await channelMeantAt(_store, radioKey, target);
      if (channel != null) await _keepChannel(target, channel);
      return channel;
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('main chat: $e');
      return null;
    }
  }

  Future<void> _keepChannel(String? thread, NamedChannel? channel) => _set(
    safetyTargetChannelSetting,
    channel == null
        ? null
        : jsonEncode({
            'thread': thread,
            'key': channel.key,
            'name': channel.name,
          }),
  );

  SafetyState get _current => state.value ?? const SafetyState();
  CallingForHelp get _calling => ref.read(callingForHelpProvider);

  static List<String> _keys(String? raw) {
    if (raw == null) return const [];
    try {
      return [
        for (final k in jsonDecode(raw) as List<Object?>)
          if (k is String) k,
      ];
    } on Object {
      return const [];
    }
  }

  /// Adds a trip contact (public key, hex), up to [maxTripContacts].
  Future<void> addTripContact(String key) async {
    final list = _current.tripContacts;
    if (list.contains(key) || list.length >= maxTripContacts) return;
    await _saveTrip([...list, key]);
  }

  Future<void> removeTripContact(String key) =>
      _saveTrip(_current.tripContacts.where((k) => k != key).toList());

  Future<void> _saveTrip(List<String> keys) async {
    _beforeChange();
    await _set(tripContactsSetting, jsonEncode(keys));
    state = AsyncData(_current.copyWith(tripContacts: List.unmodifiable(keys)));
  }

  /// Warn when a trip contact is quiet for [limit]; null turns it off.
  Future<void> setQuietLimit(Duration? limit) async {
    await _set(quietLimitSetting, limit?.inMinutes);
    state = AsyncData(_current.copyWith(quietLimit: limit));
  }

  Future<void> _set(String key, Object? value) => value == null
      ? _store.removeSetting(key)
      : _store.saveSetting(
          key,
          value is DateTime ? '${value.millisecondsSinceEpoch}' : '$value',
        );

  /// Under the cover it isn't known who changes the list. What it was before
  /// is kept, and counts again once the cover is down.
  void _beforeChange() {
    if (ref.read(coverModeProvider)) {
      ref.read(quietCallProvider.notifier).noteListBefore(_current.list);
    }
  }

  /// Sets the main chat, or clears it with null (trip contacts only). A
  /// channel is the one that the radio has at [thread] now.
  Future<void> setTarget(String? thread) async {
    if (!state.hasValue) await future;
    final radioKey = ref.read(radioKeyProvider);
    final channel = thread == null || radioKey == null || thread[0] != 'c'
        ? null
        : await channelAt(_store, radioKey, thread);
    choose(thread, channel: channel);
    await keepTarget();
  }

  /// Makes [thread] the main chat at once, because the person said so.
  /// [keepTarget] stores it.
  void choose(String? thread, {NamedChannel? channel}) {
    _beforeChange();
    moveTarget(thread, channel: channel);
  }

  /// Sets the main chat at once, for when another radio is put in use: a
  /// slot number of one radio means nothing on the other. [keepTarget]
  /// stores it.
  void moveTarget(String? thread, {NamedChannel? channel}) => state = AsyncData(
    _current.copyWith(
      target: thread,
      targetKey: channel?.key,
      targetName: channel?.name,
    ),
  );

  Future<void> keepTarget() async {
    final s = _current;
    await _set(safetyTargetSetting, s.target);
    await _keepChannel(s.target, switch ((s.targetKey, s.targetName)) {
      (final key?, final name) => (key: key, name: name ?? ''),
      _ => null,
    });
  }

  /// Puts [list] in place at once, and then stores it.
  Future<void> putList(SafetyList list) async {
    final main = list.main;
    state = AsyncData(
      _current.copyWith(
        target: main == null ? null : threadOf(main),
        targetKey: main == null ? null : keyOf(main),
        targetName: list.name,
        tripContacts: List.unmodifiable(list.trip),
      ),
    );
    await _set(tripContactsSetting, jsonEncode(list.trip));
    await keepTarget();
  }

  Future<List<String>> _chosen() async => chatsOf(await chosen());

  /// Who the person chose, with the channel's key. What was changed under the
  /// cover doesn't count once it is down.
  Future<SafetyList> chosen() async {
    final own = ref.exists(quietCallProvider)
        ? ref.read(quietCallProvider.notifier).listBefore
        : null;
    if (own != null) return own;
    final s = _current;
    if (s.targetKey == null && (s.target?.startsWith('c:') ?? false)) {
      final channel = await _savedChannel(s.target);
      if (channel != null && _current.target == s.target) {
        moveTarget(s.target, channel: channel);
      }
    }
    return _current.list;
  }

  Future<void> setAlertOnMiss(bool on) async {
    await _set(checkInAlertSetting, on ? '1' : '0');
    state = AsyncData(_current.copyWith(alertOnMiss: on));
  }

  /// Starts the timer: the first check-in is due [every] from now.
  Future<void> startTimer(Duration every) => _schedule(every, _now());

  /// Stops expecting check-ins.
  Future<void> stopTimer() async {
    await _set(checkInEverySetting, null);
    await _set(checkInDueSetting, null);
    state = AsyncData(_current.copyWith(every: null, due: null));
  }

  Future<void> _schedule(
    Duration every,
    DateTime from, {
    DateTime? last,
  }) async {
    final due = from.add(every);
    await _set(checkInEverySetting, every.inMinutes);
    await _set(checkInDueSetting, due);
    if (last != null) await _set(checkInLastSetting, last);
    state = AsyncData(
      _current.copyWith(
        every: every,
        due: due,
        lastCheckIn: last ?? _current.lastCheckIn,
      ),
    );
  }

  /// Sends a check-in of [kind] with a position to everyone, keeps a record
  /// of who it went to, and restarts the timer if it's on. False when it
  /// may have gone out on another network.
  Future<bool> checkIn([CheckInKind kind = CheckInKind.ok]) =>
      _calling.sending(() => _checkIn(kind));

  Future<bool> _checkIn(CheckInKind kind) async {
    final now = _now();
    final (:at, old: _, :home) = await _ready();
    final text = checkInText(at, kind: kind);
    final sends = await _call(SafetyCall.checkIn, text, home: home);
    final record = CheckInRecord(kind: kind, at: now, text: text, sends: sends);
    await _set(checkInRecordSetting, record.toJson());
    state = AsyncData(_current.copyWith(lastRecord: record));
    final every = _current.every;
    if (every != null) {
      await _schedule(every, now, last: now);
    } else {
      await _set(checkInLastSetting, now);
      state = AsyncData(_current.copyWith(lastCheckIn: now));
    }
    return home;
  }

  /// Sends a call for help with a position, and keeps sending it every
  /// [sosRepeatProvider] until someone answers or [endSos] is called.
  /// While one is going on, this sends it again straight away. False when
  /// it may have gone out on another network.
  ///
  /// [go] is asked at the last moment before it is sent. When it says no,
  /// nothing goes out and this throws [CallTakenBack]. With [reopen] an SOS
  /// that someone answered starts to repeat again. Without [look] the phone
  /// isn't asked for its position once more.
  Future<bool> sendSos({
    bool Function()? go,
    bool reopen = false,
    bool look = true,
  }) => _calling.during(
    SafetyCall.sos,
    _now,
    () => _sendSos(go: go, reopen: reopen, look: look),
  );

  bool _repeating = false;

  /// Sends the SOS going on again when [sosRepeatProvider] is over.
  Future<void> repeatIfDue() async {
    final last = _current.sosLastSent;
    if (_repeating || !_current.sosRepeating || last == null) return;
    if (_now().difference(last) < ref.read(sosRepeatProvider)) return;
    _repeating = true;
    try {
      await sendSos();
    } finally {
      _repeating = false;
    }
  }

  /// The chats [call] goes to. What the second PIN started goes to those who
  /// were chosen then, whatever was changed while it hid.
  Future<List<String>> _peopleFor(
    SafetyCall call, {
    bool answers = false,
  }) async {
    final now = await _chosen();
    // Whoever an SOS went to stays with it until it ends.
    final went = switch (call) {
      SafetyCall.sos when _current.sosActive => await sosCarriers(
        ref,
        rounds: true,
      ),
      SafetyCall.allClear => await sosCarriers(ref),
      _ => const <String, List<String>>{},
    }[ref.read(radioKeyProvider)];
    final all = went == null ? now : eachOnce([...now, ...went]);
    if (!ref.exists(quietCallProvider)) return all;
    try {
      return await ref
          .read(quietCallProvider.notifier)
          .peopleFor(all, call, answers: answers);
    } on Object {
      return all;
    }
  }

  /// The chats where an answer to the SOS counts.
  Future<List<String>> sosPeople() => _peopleFor(SafetyCall.sos, answers: true);

  /// Drops what an earlier SOS left behind. One that never got out leaves
  /// nothing to take back. Never throws.
  Future<void> _clearLastSos() async {
    try {
      await _set(sosCarriersSetting, null);
      await _forgetAllClears();
    } on Object catch (e) {
      if (ref.mounted) {
        ref.read(connectionLogProvider).add('clearing the last SOS: $e');
      }
    }
  }

  Future<bool> _sendSos({
    required bool Function()? go,
    required bool reopen,
    required bool look,
  }) async {
    final now = _now();
    final s = _current;
    final ended = _calling._ended;
    bool stillOn() =>
        (!s.sosActive || ended == _calling._ended) && (go?.call() ?? true);
    // Beside finding the position: it must not hold up the SOS, or stop it.
    // A call that is tried on and on says only once that it was refused.
    if (!s.sosActive && go == null) ref.read(failedCallsProvider).clear();
    final cleared = s.sosActive ? null : _clearLastSos();
    final sends = s.sosActive ? s.sosSends + 1 : 1;
    final (:at, :old, :home) = await _ready(isCall: true, look: look);
    final people = await _peopleFor(SafetyCall.sos);
    if (!stillOn()) {
      throw CallTakenBack(ref.read(appL10nProvider).sosEnded('false'));
    }
    if (reopen) await reopenSos();
    await _callOnAll(
      SafetyCall.sos,
      sosText(at, send: sends, old: old),
      home: home,
      people: people,
      noteAfter: cleared,
    );
    // Ended while it went out: it must not start again.
    if (s.sosActive && ended != _calling._ended) return home;
    final since = s.sosSince ?? now;
    await _set(sosSinceSetting, since);
    await _set(sosLastSetting, now);
    await _set(sosSendsSetting, sends);
    state = AsyncData(
      _current.copyWith(sosSince: since, sosLastSent: now, sosSends: sends),
    );
    if (!s.sosActive && go == null && look) {
      unawaited(_askForPlace(hadNone: at == null));
    }
    return home;
  }

  /// Calls for help once, with a position, the same way as an SOS. [own] are
  /// the person's own words; without any it says what an SOS says. False
  /// when it may have gone out on another network. [go] is as in [sendSos].
  /// [again] is for those an earlier try didn't reach.
  Future<bool> sendHelpOnce(
    String? own, {
    bool Function()? go,
    bool again = false,
    bool look = true,
  }) => _calling.during(
    SafetyCall.once,
    _now,
    () => _sendHelpOnce(own, go: go, again: again, look: look),
  );

  Future<bool> _sendHelpOnce(
    String? own, {
    required bool Function()? go,
    required bool again,
    required bool look,
  }) async {
    if ((await _peopleFor(SafetyCall.once)).isEmpty) {
      throw SafetyException(ref.read(appL10nProvider).chooseWhoFirst);
    }
    if (!again && go == null) ref.read(failedCallsProvider).clear();
    final cleared = again || _current.sosActive ? null : _clearLastSos();
    final (:at, :old, :home) = await _ready(isCall: true, look: look);
    final people = await _peopleFor(SafetyCall.once);
    if (!(go?.call() ?? true)) {
      throw CallTakenBack(ref.read(appL10nProvider).sosEnded('false'));
    }
    await _callOnAll(
      SafetyCall.once,
      helpText(at, own, old),
      home: home,
      people: people,
      noteAfter: cleared,
    );
    return home;
  }

  /// What the first call for help would say now, and the chats it would go
  /// to. It only reads what the phone knows already and sends the radio
  /// nothing, not even a question.
  Future<({String text, List<String> threads})> rehearse({String? own}) async {
    var at = await _phonePlace();
    if (at == null) {
      if (ref.read(connectionProvider) case Connected(:final radio)) {
        final there = MeshSync.positionOf(radio.self);
        if (there != null) at = LatLng(there.lat, there.lon);
      }
    }
    return (text: helpText(at, own), threads: await _chosen());
  }

  /// Lets an SOS that someone answered repeat again: help is needed anew.
  Future<void> reopenSos() async {
    if (!_current.sosActive || _current.sosRepeating) return;
    await _set(sosAnsweredSetting, null);
    state = AsyncData(_current.copyWith(sosAnsweredBy: null));
  }

  /// Someone answered the SOS: it stops repeating, but stays on until
  /// [endSos].
  Future<void> markSosAnswered(String who) async {
    if (!_current.sosRepeating) return;
    await _set(sosAnsweredSetting, who);
    state = AsyncData(_current.copyWith(sosAnsweredBy: who));
  }

  /// Ends the SOS. With [allClear], tells the chat "I'm safe" first. False
  /// when that may have gone out on another network.
  Future<bool> endSos({bool allClear = true}) =>
      _calling.sending(() => _endSos(allClear: allClear));

  Future<bool> _endSos({required bool allClear}) async {
    var home = true;
    _calling.ending();
    if (allClear) {
      final ready = await _ready();
      home = ready.home;
      await _sayAllClear(safeText(ready.at), home: home);
    }
    await _forgetCalls();
    for (final key in [
      sosSinceSetting,
      sosLastSetting,
      sosSendsSetting,
      sosAnsweredSetting,
      sosCarriersSetting,
    ]) {
      await _set(key, null);
    }
    _calling.end();
    if (ref.exists(quietCallProvider)) {
      ref.read(quietCallProvider.notifier).noteEnded();
    }
    state = AsyncData(
      _current.copyWith(
        sosSince: null,
        sosLastSent: null,
        sosSends: 0,
        sosAnsweredBy: null,
      ),
    );
    return home;
  }

  /// Sends the latest check-in again to [threads] (the ones it missed),
  /// and updates the record with the new messages.
  Future<bool> resendCheckIn(Set<String> threads) =>
      _calling.sending(() => _resendCheckIn(threads));

  Future<bool> _resendCheckIn(Set<String> threads) async {
    final record = _current.lastRecord;
    if (record == null || threads.isEmpty) return true;
    final (at: _, old: _, :home) = await _ready(position: false);
    await _noteSends(
      await _call(SafetyCall.checkIn, record.text, home: home, only: threads),
    );
    return home;
  }

  /// Puts [again] in the latest check-in's record in place of what went to
  /// the same people before.
  Future<void> _noteSends(List<CheckInSend> again) async {
    final record = _current.lastRecord;
    if (record == null) return;
    final next = CheckInRecord(
      kind: record.kind,
      at: record.at,
      text: record.text,
      sends: [
        for (final s in record.sends)
          again.where((a) => sameChat(a.thread, s.thread)).firstOrNull ?? s,
      ],
    );
    await _set(checkInRecordSetting, next.toJson());
    state = AsyncData(_current.copyWith(lastRecord: next));
  }

  /// Sends a trip brief to the main chat and trip contacts. Returns how
  /// many it went to. It isn't urgent, so on another network it isn't sent.
  Future<int> sendTripBrief(String text) async {
    if (ref.read(connectionProvider) case Connected(:final sync)
        when sync.session.away != null) {
      throw SafetyException(ref.read(appL10nProvider).netNotSentAway);
    }
    final sends = await _send(text);
    return sends.where((s) => s.messageId != null).length;
  }

  /// Tells the chat a check-in was missed. The timer stops so it isn't
  /// sent again; checking in starts it again.
  Future<bool> sendMissed() =>
      _calling.during(SafetyCall.missed, _now, _sendMissed);

  Future<bool> _sendMissed() async {
    final due = _current.due;
    final (:at, old: _, :home) = await _ready();
    await _callOnAll(SafetyCall.missed, missedText(at, due: due), home: home);
    await _set(checkInDueSetting, null);
    state = AsyncData(_current.copyWith(due: null));
    return home;
  }

  /// Finds the position and meanwhile gets the radio back from a network
  /// scan, which it gives [goHomeLimitProvider]. For [isCall] and [look] see
  /// [_position].
  Future<({LatLng? at, Duration? old, bool home})> _ready({
    bool position = true,
    bool isCall = false,
    bool look = true,
  }) async {
    final limit = ref.read(goHomeLimitProvider);
    final scan = ref.read(networkScanProvider.notifier);
    final coming = scan.comeHome(limit);
    final found = position ? await _position(isCall: isCall, look: look) : null;
    // Asked twice, since a scan can start while the position is looked for.
    return (
      at: found?.at,
      old: found?.old,
      home: await coming && await scan.comeHome(limit),
    );
  }

  /// Makes a call on the radio in use and, when the person chose that, on
  /// the others. If only others could send it, it counts as sent, and the
  /// radio in use sends it once it is back.
  Future<void> _callOnAll(
    SafetyCall call,
    String text, {
    required bool home,
    List<String>? people,
    Future<void>? noteAfter,
  }) async {
    final radioKey = ref.read(radioKeyProvider);
    final recipients = people ?? await _peopleFor(call);
    final isSos = call == SafetyCall.sos || call == SafetyCall.once;
    final at = _now();
    var sends = const <CheckInSend>[];
    final noted = isSos && radioKey != null
        ? (noteAfter ?? Future.value()).then(
            (_) => noteSosCarrier(
              ref,
              radioKey,
              recipients,
              repeats: call == SafetyCall.sos,
            ),
          )
        : null;
    final others = callOnOthers(
      ref,
      text,
      recipients,
      isSos: isSos,
      repeats: call == SafetyCall.sos,
      noteAfter: noteAfter,
    );
    void note([ReachedElsewhere elsewhere = nobodyElsewhere]) {
      if (!isSos || !ref.mounted || !ref.exists(quietCallProvider)) return;
      ref
          .read(quietCallProvider.notifier)
          .noteRound(
            at: at,
            radioKey: radioKey,
            text: text,
            once: call == SafetyCall.once,
            sends: sends,
            elsewhere: elsewhere,
          );
    }

    try {
      sends = await _call(call, text, home: home, exactly: people);
      // At once, since another radio can take much longer.
      note();
    } on Object {
      final reached = await others;
      if (reached.count == 0) {
        await noted;
        rethrow;
      }
      if (radioKey != null) {
        await _keep(
          radioKey,
          call,
          text,
          // Whoever wasn't reached at all is tried again on its own.
          only: call == SafetyCall.once ? reached.threads.toList() : null,
        );
      }
    }
    unawaited(
      others.then((reached) {
        if (reached.count > 0) note(reached);
      }),
    );
    await noted;
  }

  /// Tells everyone the SOS went to that it is over: on the radio in use,
  /// and on every other radio that sent it. One that can't now does so once
  /// it is back.
  Future<void> _sayAllClear(String text, {required bool home}) async {
    final radioKey = ref.read(radioKeyProvider);
    final carriers = await sosCarriers(ref)
      ..remove(radioKey);
    final others = sayOnRadios(ref, text, carriers);
    final people = await _peopleFor(SafetyCall.allClear);
    try {
      await _call(SafetyCall.allClear, text, home: home, exactly: people);
    } on Object {
      final missed = await others;
      if (missed.length == carriers.length) rethrow; // nobody was told
      if (radioKey != null) {
        await _keep(radioKey, SafetyCall.allClear, text, only: people);
      }
    }
    for (final MapEntry(key: other, value: threads) in (await others).entries) {
      await _keep(other, SafetyCall.allClear, text, only: threads);
    }
  }

  /// Takes back every call for help that waits to go out again on any radio.
  /// Never throws.
  Future<void> _forgetCalls() =>
      _forget(const {SafetyCall.sos, SafetyCall.once});

  /// The same for the one message of the second PIN.
  Future<void> forgetMessage() => _forget(const {SafetyCall.once});

  Future<void> _forget(Set<SafetyCall> kinds) async {
    try {
      final waiting = await _store
          .watchSettingsWithPrefix(safetyAgainSetting(''))
          .first;
      for (final radioKey in waiting.keys) {
        await _changeAgain(
          radioKey,
          (calls) => calls.removeWhere((call, _) => kinds.contains(call)),
        );
      }
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('calls: $e');
    }
  }

  /// Drops every "I'm safe" that still waits to go out: this person needs
  /// help again. Who would have heard it still hears of the end of this SOS.
  Future<void> _forgetAllClears() async {
    try {
      final waiting = await _store
          .watchSettingsWithPrefix(safetyAgainSetting(''))
          .first;
      for (final MapEntry(key: radioKey, value: raw) in waiting.entries) {
        final again = _decodeAgain(raw)[SafetyCall.allClear];
        if (again == null) continue;
        await _changeAgain(
          radioKey,
          (calls) => calls.remove(SafetyCall.allClear),
        );
        if (again.only case final threads?) {
          await noteSosCarrier(ref, radioKey, threads, repeats: false);
        }
      }
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('SOS: $e'); // it goes out anyway
    }
  }

  /// Has the radio [radioKey] say [text] later, to everyone or just [only].
  Future<void> _keep(
    String radioKey,
    SafetyCall call,
    String text, {
    List<String>? only,
  }) => _changeAgain(
    radioKey,
    (calls) => _put(calls, call, (text: text, at: _now(), only: only)),
  );

  /// Puts [again] in [calls], or takes [call] out with null. What it says
  /// takes the place of what was to be said before.
  static void _put(
    Map<SafetyCall, _Again> calls,
    SafetyCall call,
    _Again? again,
  ) {
    if (call == SafetyCall.checkIn) calls.remove(SafetyCall.missed);
    if (call == SafetyCall.allClear) {
      calls
        ..remove(SafetyCall.sos)
        ..remove(SafetyCall.once);
    }
    if (call == SafetyCall.sos || call == SafetyCall.once) {
      calls.remove(SafetyCall.allClear);
    }
    again == null ? calls.remove(call) : calls[call] = again;
  }

  /// Sends [text] to everyone, or just those in [only]. When the radio
  /// isn't [home] it goes out all the same: better on a network where
  /// nobody may hear it than not at all. The person is told, and it is
  /// sent again by [sendAgain].
  Future<List<CheckInSend>> _call(
    SafetyCall call,
    String text, {
    required bool home,
    Set<String>? only,
    List<String>? exactly,
  }) async {
    // Read first: it can change while this goes out.
    final radioKey = ref.read(radioKeyProvider);
    Future<List<CheckInSend>> send() => RadioSession.urgently(
      () => _send(
        text,
        only: only,
        exactly: exactly,
        isCall: call == SafetyCall.sos || call == SafetyCall.once,
      ),
    );
    final sends = home ? await send() : await RadioSession.whileAway(send);
    if (radioKey == null) return sends;
    await _changeAgain(
      radioKey,
      (calls) => _put(
        calls,
        call,
        home ? null : (text: text, at: _now(), only: only?.toList() ?? exactly),
      ),
    );
    if (!home) {
      final l10n = ref.read(appL10nProvider);
      await ref
          .read(messageNotifierProvider)
          .show(
            id: safetyAwayId,
            title: l10n.netHelpAwayTitle,
            body: l10n.netHelpAwayBody,
            chat: (thread: '', title: '', isChannel: false),
            kind: AlertKind.safety,
            radioKey: radioKey,
          );
    }
    return sends;
  }

  Future<void> _changeAgain(
    String radioKey,
    void Function(Map<SafetyCall, _Again> calls) change,
  ) => _store.changeSetting(safetyAgainSetting(radioKey), (raw) {
    final calls = _decodeAgain(raw);
    change(calls);
    return calls.isEmpty ? null : _encodeAgain(calls);
  });

  bool _sendingAgain = false;
  bool _onceMore = false;

  /// Sends what may have gone out on another network once more, now that
  /// the radio is on its own. What can't be sent stays for the next time.
  Future<void> sendAgain() async {
    // Asked while it is busy, perhaps with another radio: once more, then.
    _onceMore = true;
    if (_sendingAgain) return;
    _sendingAgain = true;
    try {
      await future;
      while (_onceMore) {
        _onceMore = false;
        await _sendAgain();
      }
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('sent again: $e');
    } finally {
      _sendingAgain = false;
    }
  }

  Future<void> _sendAgain() async {
    for (final call in SafetyCall.values) {
      try {
        if (!await _sendOneAgain(call)) return;
      } on Object catch (e) {
        // It must not hold back the others, which can matter more.
        if (!ref.mounted) return;
        ref.read(connectionLogProvider).add('sent again: $e');
      }
    }
  }

  /// Sends [call] once more if it waits. False when nothing can be sent now.
  Future<bool> _sendOneAgain(SafetyCall call) async {
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null) return false;
    // Read each time: a call made meanwhile can have taken it back.
    final again = _decodeAgain(
      await _store.setting(safetyAgainSetting(radioKey)),
    )[call];
    // No waiting from here until it is sent.
    final connection = ref.read(connectionProvider);
    if (connection is! Connected || connection.radio.key != radioKey) {
      return false;
    }
    if (again == null) return true;
    if (connection.sync.session.away != null) return false;
    if (call == SafetyCall.allClear && _needsHelp) return true;
    final late = _now().difference(again.at);
    if (call == SafetyCall.sos) {
      // With the newest position. One that was answered or ended is over.
      if (_current.sosRepeating) await sendSos();
    } else if (late < const Duration(days: 1)) {
      final exact = call == SafetyCall.allClear || call == SafetyCall.once;
      final when = again.at.toLocal();
      final sends = await _calling.sending(
        () => RadioSession.urgently(
          () => _send(
            // Nobody should take an old position for a new one.
            late < const Duration(minutes: 10)
                ? again.text
                : '${again.text} (from ${_clock(when)})',
            only: exact ? null : again.only?.toSet(),
            exactly: exact ? again.only : null,
            isCall: call == SafetyCall.once,
          ),
        ),
      );
      if (call == SafetyCall.checkIn) await _noteSends(sends);
    }
    await _changeAgain(radioKey, (now) {
      if (now[call]?.at == again.at) now.remove(call);
    });
    return true;
  }

  /// Whether this person is calling for help, or tried to just now.
  bool get _needsHelp => _current.sosActive || _calling.isOn(_now());

  /// Has [sync], a radio beside the one in use, say the "I'm safe" that
  /// waits for it. True when it still waits.
  Future<bool> sayWaitingAllClear(MeshSync sync) async {
    final radioKey = sync.radio?.key;
    if (radioKey == null) return false;
    await future;
    final again = _decodeAgain(
      await _store.setting(safetyAgainSetting(radioKey)),
    )[SafetyCall.allClear];
    final threads = again?.only;
    if (again == null || threads == null) return false;
    if (_needsHelp || sync.session.away != null) return true;
    var left = const <String>[];
    final late = _now().difference(again.at);
    if (late < const Duration(days: 1)) {
      left = await sayOn(
        ref,
        sync,
        late < const Duration(minutes: 10)
            ? again.text
            : '${again.text} (from ${_clock(again.at.toLocal())})',
        threads,
      );
    }
    await _changeAgain(radioKey, (calls) {
      if (calls[SafetyCall.allClear]?.at != again.at) return;
      left.isEmpty
          ? calls.remove(SafetyCall.allClear)
          : calls[SafetyCall.allClear] = (
              text: again.text,
              at: again.at,
              only: left,
            );
    });
    return left.isNotEmpty;
  }

  /// Goes on with the SOS on the radio that was just put in use: at once, or
  /// as soon as it is connected.
  Future<void> goOnWithSos() async {
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null || !_current.sosRepeating) return;
    if ((await sosPeople()).isEmpty) return;
    await _keep(radioKey, SafetyCall.sos, '');
    await sendAgain();
  }

  /// The phone's position, or null. Under the cover it never asks to be
  /// allowed to look: that would show that something is going on.
  Future<LatLng?> _phonePlace() async {
    try {
      final find = ref.read(coverModeProvider)
          ? allowedPhonePositionProvider
          : phonePositionProvider;
      return await ref.read(find)().timeout(const Duration(seconds: 15));
    } on Object {
      return null;
    }
  }

  /// The phone's position, else the radio's advertised one. A call for help
  /// that the second PIN began ([isCall]) has one from when it was entered.
  /// That is used while it is new, and with its age when the phone says
  /// nothing now, as it may with the screen off. Without [look] the phone
  /// isn't asked.
  Future<({LatLng at, Duration? old})?> _position({
    required bool isCall,
    required bool look,
  }) async {
    final quiet = isCall && ref.exists(quietCallProvider)
        ? ref.read(quietCallProvider.notifier)
        : null;
    final kept = quiet?.place;
    if (kept != null && kept.age < placeIsNew) return (at: kept.at, old: null);
    // A question on the screen must not hold up a call for help.
    final here = look && !(isCall && await ref.read(asksForPositionProvider)())
        ? await _phonePlace()
        : null;
    if (here != null) {
      quiet?.keepPlace(here, _now());
      return (at: here, old: null);
    }
    if (kept != null && !await _radioFindsItself()) {
      return (at: kept.at, old: quiet?.place?.age ?? kept.age);
    }
    final there = await _radioPlace();
    if (there != null) return (at: there, old: null);
    return kept == null ? null : (at: kept.at, old: kept.age);
  }

  /// Asks to be allowed to find the phone, now that the first SOS is out, so
  /// the next ones can say where it is. One that had no position at all goes
  /// out again as soon as there is one.
  Future<void> _askForPlace({required bool hadNone}) async {
    try {
      if (ref.read(coverModeProvider)) return;
      if (!await ref.read(asksForPositionProvider)()) return;
      final here = await ref.read(phonePositionProvider)();
      if (here == null || !hadNone || !ref.mounted) return;
      if (_current.sosRepeating) await sendSos();
    } on Object catch (e) {
      if (ref.mounted) {
        ref.read(connectionLogProvider).add('asking where the phone is: $e');
      }
    }
  }

  /// Whether the radio in use has a position of its own that is on. Another
  /// one only says where it was put once.
  Future<bool> _radioFindsItself() async {
    final state = ref.read(connectionProvider);
    if (state is! Connected) return false;
    try {
      final set = await RadioSession.urgently(state.sync.customSettings)
          .timeout(const Duration(seconds: 3));
      return (set['gps'] ?? '0') != '0';
    } on Object {
      return false;
    }
  }

  Future<LatLng?> _radioPlace() async {
    final state = ref.read(connectionProvider);
    if (state is Connected) {
      ({double lat, double lon})? there;
      try {
        // It may have moved since it connected.
        there = await RadioSession.urgently(
          () => state.sync.readPosition(timeout: const Duration(seconds: 3)),
        );
      } on Object {
        // Better where it was than nothing.
      }
      there ??= MeshSync.positionOf(state.radio.self);
      if (there != null) return LatLng(there.lat, there.lon);
    }
    return null;
  }

  /// Sends [text] to everyone chosen (or just those in [only]), or to the
  /// chats [exactly]. With [isCall] it is a call for help that can be tried
  /// many times. Returns what went to each; throws only when nothing
  /// could be sent at all.
  Future<List<CheckInSend>> _send(
    String text, {
    Set<String>? only,
    List<String>? exactly,
    bool isCall = false,
  }) async {
    final targets =
        exactly ??
        [
          for (final chat in await _chosen())
            if (only == null || only.any((o) => sameChat(o, chat))) chat,
        ];
    if (targets.isEmpty) {
      throw SafetyException(ref.read(appL10nProvider).chooseWhoFirst);
    }
    final state = ref.read(connectionProvider);
    if (state is! Connected) {
      throw SafetyException(ref.read(appL10nProvider).notConnectedToRadio);
    }
    final sends = <CheckInSend>[];
    Object? firstError;
    for (final thread in targets) {
      try {
        final messageId = await sayInChat(
          ref,
          state.sync,
          thread,
          text,
          signed: (await ref.read(postSigningProvider.future)).safety,
          isCall: isCall,
        );
        sends.add((thread: thread, messageId: messageId));
      } on RadioRequestException catch (e) {
        firstError ??= e;
        sends.add((thread: thread, messageId: null));
      } on ArgumentError catch (e) {
        // This channel is gone, or its name leaves no room. The others must
        // still hear it.
        firstError ??= e;
        sends.add((thread: thread, messageId: null));
      }
    }
    if (sends.every((s) => s.messageId == null)) throw firstError!;
    return sends;
  }
}

/// One call to send again: its words, when it was made, and to whom (null
/// for everyone).
typedef _Again = ({String text, DateTime at, List<String>? only});

Map<SafetyCall, _Again> _decodeAgain(String? raw) {
  if (raw == null) return {};
  try {
    final j = jsonDecode(raw) as Map<String, Object?>;
    return {
      for (final call in SafetyCall.values)
        if (j[call.name] case {'text': final String text, 'at': final int at})
          call: (
            text: text,
            at: DateTime.fromMillisecondsSinceEpoch(at),
            only: switch ((j[call.name]! as Map)['to']) {
              final List<Object?> to => to.whereType<String>().toList(),
              _ => null,
            },
          ),
    };
  } on Object {
    return {};
  }
}

String _encodeAgain(Map<SafetyCall, _Again> calls) => jsonEncode({
  for (final MapEntry(:key, value: c) in calls.entries)
    key.name: {
      'text': c.text,
      'at': c.at.millisecondsSinceEpoch,
      'to': ?c.only,
    },
});

/// Sends calls for help and check-ins that may have gone out on another
/// network once more, as soon as the radio is back on its own.
final safetyAgainProvider = Provider<void>((ref) {
  final connected = ref.watch(connectionProvider.select((s) => s is Connected));
  final away = ref.watch(awayFromHomeNetworkProvider.select((a) => a != null));
  if (!connected || away) return;
  void look() => unawaited(ref.read(safetyProvider.notifier).sendAgain());
  // Again every minute, for what the radio wouldn't take.
  final timer = Timer.periodic(const Duration(minutes: 1), (_) => look());
  ref.onDispose(timer.cancel);
  look();
});

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

/// With [old] it says how long ago that was, from two minutes on.
String _where(LatLng? p, {String lead = 'Position', Duration? old}) => p == null
    ? '$lead unknown.'
    : '$lead ${p.latitude.toStringAsFixed(5)},'
          '${p.longitude.toStringAsFixed(5)}'
          '${switch (old?.inMinutes ?? 0) {
            < 2 => '',
            final m when m < 60 => ' ($m min old)',
            final m => ' (${m ~/ 60} h old)',
          }}';

/// The SOS message. Repeats carry their number, so people can tell it's
/// still going on and see the newest position.
String sosText(LatLng? p, {int send = 1, Duration? old}) =>
    '${send > 1 ? 'SOS ($send)' : 'SOS'} - I need help. '
    '${_where(p, old: old)}';

/// A call for help that is sent once: [own] words with the position, or
/// without any what an SOS says.
String helpText(LatLng? p, [String? own, Duration? old]) {
  if (own == null || own.isEmpty) return sosText(p, old: old);
  final ends = RegExp(r'[.!?…。！？]$').hasMatch(own);
  return '$own${ends ? '' : '.'} ${_where(p, old: old)}';
}

/// The all-clear that ends an SOS.
String safeText(LatLng? p) => "I'm safe now - SOS over. ${_where(p)}";

/// The check-in message.
String checkInText(LatLng? p, {CheckInKind kind = CheckInKind.ok}) =>
    'Check-in: ${kind.label}. ${_where(p)}';

/// The message sent when a check-in is missed.
String missedText(LatLng? p, {DateTime? due}) {
  final when = due == null ? '' : ' (due ${_clock(due)})';
  return 'Missed check-in$when. No reply from me. ${_where(p, lead: 'Last known position')}';
}

/// Notification id for the check-in reminder, kept apart from message ids.
const checkInReminderId = 0x7FFF0001;

/// Notification id for a call that may have gone out on another network.
const safetyAwayId = 0x7FFF0002;

/// Runs the check-in timer: reminds the person when a check-in is due,
/// and after [checkInGraceProvider] sends the missed check-in to the chat
/// (when they chose that). Runs while the app does, which is all the time
/// a radio is connected thanks to the background connection.
final checkInWatchdogProvider = Provider<void>((ref) {
  Timer? timer;
  var reminded = false;
  DateTime? lastDue;

  Future<void> fire() async {
    final s = ref.read(safetyProvider).value;
    final due = s?.due;
    if (s == null || due == null) return;
    final now = ref.read(safetyClockProvider)();
    final grace = ref.read(checkInGraceProvider);
    final notifier = ref.read(messageNotifierProvider);
    final target = s.chats.firstOrNull;
    final radioKey = ref.read(radioKeyProvider);
    if (!now.isBefore(due) && !reminded) {
      reminded = true;
      if (target != null &&
          radioKey != null &&
          // The phone may have shown its own copy of this reminder already,
          // and one that was swiped away isn't shown a second time.
          !await checkInReminderShown(ref, due)) {
        await takeBackCheckInAlarm(ref);
        final chat = await linkTo(
          ref.read(storeProvider),
          radioKey,
          target,
          name: s.targetName,
        );
        await notifier.show(
          id: checkInReminderId,
          title: ref.read(appL10nProvider).checkInDue,
          body: s.alertOnMiss
              ? ref
                    .read(appL10nProvider)
                    .checkInDueOrTold(chat.title, grace.inMinutes)
              : ref.read(appL10nProvider).checkInDueBody,
          chat: chat,
          kind: AlertKind.safety,
          radioKey: radioKey,
        );
        await noteCheckInReminded(ref, due);
      }
    }
    if (s.alertOnMiss && !now.isBefore(due.add(grace))) {
      try {
        await ref.read(safetyProvider.notifier).sendMissed();
      } on Object catch (e) {
        // Not connected: try again on the next tick.
        ref.read(connectionLogProvider).add('missed check-in: $e');
      }
    }
  }

  void follow(SafetyState? s) {
    final due = s?.due;
    if (due != lastDue) {
      lastDue = due;
      reminded = false;
    }
    timer?.cancel();
    timer = null;
    if (due == null) return;
    // A minute tick is plenty for a timer measured in hours, and keeps
    // working after the phone's clock jumps.
    timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(fire()),
    );
    unawaited(fire());
  }

  ref.onDispose(() => timer?.cancel());
  follow(ref.read(safetyProvider).value);
  ref.listen(safetyProvider, (_, next) => follow(next.value));
});

/// Whether [m], arriving in the SOS chat, answers the SOS. Anything in a
/// direct chat does. On a channel, where others keep talking, only a
/// message that mentions [myName] or says SOS does.
bool answersSos(Message m, {String? myName}) {
  // A machine answered, not a person.
  if (isAutomated(m.body)) return false;
  if (m.kind == MessageKind.direct) return true;
  final text = m.body.toLowerCase();
  if (RegExp(r'\bsos\b').hasMatch(text)) return true;
  final name = myName?.trim().toLowerCase();
  return name != null && name.isNotEmpty && text.contains(name);
}

/// Keeps an SOS going: sends it again every [sosRepeatProvider] until it
/// is answered or ended, and counts any message arriving in the SOS chat
/// after it started as an answer.
final sosWatchdogProvider = Provider<void>((ref) {
  Timer? timer;
  StreamSubscription<Message>? replies;

  Future<void> tick() async {
    if (!ref.read(safetyProvider).hasValue) return;
    try {
      await ref.read(safetyProvider.notifier).repeatIfDue();
    } on CallTakenBack {
      // Ended meanwhile.
    } on Object catch (e) {
      // Not connected: try again on the next tick.
      ref.read(connectionLogProvider).add('SOS repeat: $e');
    }
  }

  Future<void> heard(Message m, {bool collected = false}) async {
    final s = ref.read(safetyProvider).value;
    final since = s?.sosSince;
    if (s == null || !s.sosRepeating || since == null) return;
    if (m.outgoing || m.storedAt < since.millisecondsSinceEpoch) return;
    if (collected) {
      // Only what was surely written after the SOS began. In doubt it goes
      // on.
      final sent = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
      final now = ref.read(safetyClockProvider)();
      if (sent.isBefore(since) ||
          sent.isAfter(now.add(const Duration(minutes: 1)))) {
        return;
      }
    }
    // By the key: a radio can have the channel in any place, and another
    // one in the place it had.
    final chat = await whoseChat(ref.read(storeProvider), m);
    final people = await ref.read(safetyProvider.notifier).sosPeople();
    if (!people.map(whoIs).contains(chat)) return;
    final state = ref.read(connectionProvider);
    final me = state is Connected ? state.radio.self.name : '';
    final names = ref.read(ownRadioNamesProvider(me));
    if (!names.any((name) => answersSos(m, myName: name))) return;
    // One radio hears the SOS that another one sends.
    if (await ref.read(heardTwiceProvider).isOwn(m)) return;
    final who = m.kind == MessageKind.channel
        ? m.senderName ?? 'Someone'
        : (await chatLinkFor(
            ref.read(storeProvider),
            m.radioKey,
            m.thread,
          )).title;
    await ref.read(safetyProvider.notifier).markSosAnswered(who);
  }

  void followConnection(RadioConnectionState state) {
    unawaited(replies?.cancel());
    replies = state is Connected
        ? state.sync.incoming.listen((m) => unawaited(heard(m)))
        : null;
  }

  void followSafety(SafetyState? s) {
    final repeating = s?.sosRepeating ?? false;
    if (repeating && timer == null) {
      timer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(tick()),
      );
    } else if (!repeating) {
      timer?.cancel();
      timer = null;
    }
  }

  ref.listen(othersCanCallProvider, (_, can) {
    if (can && ref.exists(quietCallProvider)) {
      ref.read(quietCallProvider.notifier).radioCame();
    }
  });
  final elsewhere = ref
      .read(otherRadiosIncomingProvider)
      .listen((m) => unawaited(heard(m)));
  final collected = ref.read(collectedProvider).stream.listen((from) {
    for (final m in from.messages) {
      unawaited(heard(m, collected: true));
    }
  });

  ref.onDispose(() {
    timer?.cancel();
    unawaited(replies?.cancel());
    unawaited(elsewhere.cancel());
    unawaited(collected.cancel());
  });
  followConnection(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => followConnection(next));
  followSafety(ref.read(safetyProvider).value);
  ref.listen(safetyProvider, (_, next) {
    followSafety(next.value);
    if (ref.exists(quietCallProvider)) {
      ref.read(quietCallProvider.notifier).sosChanged();
    }
  });
});

/// When someone last wrote in [thread] themself, or null for never. Leaves
/// out what a phone sent by itself. With [bySender] a message that came late
/// counts from when it was written.
Future<DateTime?> lastWrittenAt(
  MeshStore store,
  String radioKey,
  String thread, {
  bool bySender = false,
}) async {
  final m = await store.lastIncoming(
    radioKey,
    thread,
    where: (m) => !isAutomated(m.body),
  );
  if (m == null) return null;
  final stored = DateTime.fromMillisecondsSinceEpoch(m.storedAt);
  final sent = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
  return bySender && sent.isBefore(stored) ? sent : stored;
}

/// Notification ids for quiet trip contacts start here, one per contact.
const quietWarningBaseId = 0x7FFF0100;

/// Warns when a trip contact hasn't been heard from for the quiet limit:
/// no message they wrote (a check-in or anything else) since then, or since
/// the warning was turned on. What their phone sends by itself says nothing
/// about them. One warning per quiet spell.
final tripQuietWatchdogProvider = Provider<void>((ref) {
  Timer? timer;
  // When each contact was last warned about, so a spell warns once.
  final warned = <String, DateTime>{};
  // When each contact was last heard while the app ran, by the safety clock.
  final heardAt = <String, DateTime>{};
  DateTime? watchingSince;
  StreamSubscription<Message>? incoming;

  Future<void> tick() async {
    final s = ref.read(safetyProvider).value;
    final limit = s?.quietLimit;
    final radioKey = ref.read(radioKeyProvider);
    if (s == null || limit == null || radioKey == null) return;
    final now = ref.read(safetyClockProvider)();
    final since = watchingSince ?? now;
    final store = ref.read(storeProvider);
    for (final key in s.tripContacts) {
      final thread = Threads.direct(key);
      final heard =
          heardAt[key] ??
          await lastWrittenAt(store, radioKey, thread, bySender: true);
      final quietFrom = heard != null && heard.isAfter(since) ? heard : since;
      if (now.difference(quietFrom) < limit) continue;
      final last = warned[key];
      if (last != null && !last.isBefore(quietFrom)) continue;
      warned[key] = now;
      final chat = await chatLinkFor(store, radioKey, thread);
      final hours = now.difference(quietFrom).inMinutes / 60;
      final l10n = ref.read(appL10nProvider);
      await ref
          .read(messageNotifierProvider)
          .show(
            id: quietWarningBaseId + s.tripContacts.indexOf(key),
            title: l10n.goneQuiet(chat.title),
            body: heard == null || !heard.isAfter(since)
                ? l10n.nothingFromFor(chat.title, _hours(l10n, hours))
                : l10n.lastHeardFromAgo(chat.title, _hours(l10n, hours)),
            chat: chat,
            kind: AlertKind.safety,
            radioKey: radioKey,
          );
    }
  }

  void follow(SafetyState? s) {
    timer?.cancel();
    timer = null;
    if (s?.quietLimit == null || s!.tripContacts.isEmpty) {
      watchingSince = null;
      warned.clear();
      return;
    }
    // Quiet time counts from when the warning was turned on (or the app
    // started), not from before.
    watchingSince ??= ref.read(safetyClockProvider)();
    timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(tick()),
    );
  }

  void note(Message m) {
    if (m.outgoing || !m.thread.startsWith('d:')) return;
    if (isAutomated(m.body)) return;
    heardAt[m.thread.substring(2)] = ref.read(safetyClockProvider)();
  }

  // What a radio had kept says when they were there, not that they are now.
  void noteCollected(CollectedFrom from) {
    for (final m in from.messages) {
      if (m.outgoing || !m.thread.startsWith('d:')) continue;
      if (isAutomated(m.body)) continue;
      final key = m.thread.substring(2);
      final at = writtenAt(m), known = heardAt[key];
      if (known == null || known.isBefore(at)) heardAt[key] = at;
    }
  }

  void listenTo(RadioConnectionState state) {
    unawaited(incoming?.cancel());
    incoming = state is Connected ? state.sync.incoming.listen(note) : null;
  }

  final elsewhere = ref.read(otherRadiosIncomingProvider).listen(note);
  final collected = ref.read(collectedProvider).stream.listen(noteCollected);

  ref.onDispose(() {
    timer?.cancel();
    unawaited(incoming?.cancel());
    unawaited(elsewhere.cancel());
    unawaited(collected.cancel());
  });
  listenTo(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => listenTo(next));
  follow(ref.read(safetyProvider).value);
  ref.listen(safetyProvider, (_, next) => follow(next.value));
});

String _hours(AppLocalizations l10n, double h) =>
    h < 1.5 ? l10n.everyMinutes((h * 60).round()) : l10n.everyHours(h.round());
