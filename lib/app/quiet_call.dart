/// What the second PIN does besides opening the covered app: nothing, one
/// call for help, or an SOS that repeats.
///
/// Everything here keeps one promise: whoever made the person unlock the app
/// sees and hears nothing of it. The call itself is the ordinary one of
/// `safety.dart`. This only decides when it starts, remembers it so that it
/// outlives the app, and keeps it off the screen until the real PIN is used.
///
/// The choice and the call are kept in secure storage beside the PINs, so
/// they are in no backup and in no readable file.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import 'app_lock.dart';
import 'app_pin.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'position.dart';
import 'safety.dart';
import 'safety_chats.dart';
import 'safety_radios.dart';
import 'stay_awake.dart';

/// How long after the second PIN nothing is sent, so that a mistyped PIN can
/// still be put right.
const quietWait = Duration(seconds: 15);

/// How long a practice waits to be used.
const practiceTime = Duration(minutes: 10);

/// Longest text of the person's own, in UTF-8 bytes. With a position, and
/// the time when it is sent late, it still fits a channel post of a radio
/// with a long name.
const maxQuietTextBytes = 70;

/// How long to wait for a PIN that is being checked when the time is up.
const _checkLimit = Duration(seconds: 10);

/// How soon to try again what the radio wouldn't take: a few times quickly,
/// then less and less often. It goes by the age of the call, which outlives
/// the app.
const _againFirst = Duration(seconds: 20);
const _againLater = Duration(minutes: 1);
const _againRarely = Duration(minutes: 5);

/// After the first hour: while nobody has it, which never ends, and while
/// only some don't, which ends after [quietTriesFor].
const _againNobody = Duration(minutes: 15);
const _againSome = Duration(minutes: 30);

/// How long a message that some have got is tried for the others.
const quietTriesFor = Duration(hours: 24);

/// How long a position counts as where the phone is now.
const placeIsNew = Duration(minutes: 1);

/// How often further tries may look for the position. The phone may show
/// each look with a sign of its own.
const _lookAgain = Duration(minutes: 30);

/// The longest the phone is kept awake at a time for a call.
const _awakeFor = Duration(minutes: 2);

/// How long it stays awake once a round is out, for the answer of a phone
/// that it reached, or another try at one that it didn't.
const _awakeAfter = Duration(seconds: 45);

/// How many rounds of a call are remembered: the first, and the newest.
const _maxRounds = 40;

/// Names in the secure storage.
const quietChoiceName = 'notoryx_second_pin_use';
const quietPracticeName = 'notoryx_second_pin_practice';
const quietCallName = 'notoryx_second_pin_call';
const quietListName = 'notoryx_second_pin_list';

/// What the second PIN does besides opening the covered app.
enum SecondPinUse {
  nothing,

  /// One message that calls for help.
  message,

  /// An SOS, repeated until someone answers.
  sos,
}

/// What the person chose, and their own words for the one message. Without
/// any it is the words of an SOS.
typedef QuietChoice = ({SecondPinUse use, String? text});

const _noChoice = (use: SecondPinUse.nothing, text: null);

/// Whether one slip of the finger turns [a] into [b]: one digit wrong, left
/// out or too many, or two beside each other swapped.
bool pinsTooClose(String a, String b) {
  if (a == b) return true;
  if ((a.length - b.length).abs() > 1) return false;
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  final restA = a.substring(start), restB = b.substring(start);
  String after(String s, int n) => s.length < n ? '' : s.substring(n);
  if (a.length != b.length) {
    return a.length > b.length
        ? after(restA, 1) == restB
        : restA == after(restB, 1);
  }
  if (after(restA, 1) == after(restB, 1)) return true;
  return restA.length >= 2 &&
      restA[0] == restB[1] &&
      restA[1] == restB[0] &&
      after(restA, 2) == after(restB, 2);
}

/// How long after one message went out the second PIN still means that one.
const _sameCall = Duration(minutes: 2);

/// How far a call has come.
enum QuietPhase {
  /// Nothing is sent yet: the real PIN still takes it back.
  counting,

  /// The time is up, and it goes out as soon as it can.
  waiting,

  /// It went out at least once. In a practice: it would have.
  sent,

  /// A practice that the real PIN ended in time.
  cancelled,
}

/// One person or channel a round went to. Without an id the radio didn't
/// take it.
typedef QuietRecipient = ({String name, String thread, int? id});

/// One person or channel that gets the call, as it was when the second PIN
/// was entered. The chat has the channel's key with it, see
/// `safety_chats.dart`.
typedef QuietPerson = ({String name, String chat});

/// One round of a call: what it said, when, and to whom. [elsewhere] counts
/// the messages that other radios sent.
typedef QuietRound = ({
  DateTime at,
  String text,
  List<QuietRecipient> to,
  int elsewhere,
});

/// A call that the second PIN started.
final class QuietCall {
  const QuietCall({
    required this.use,
    required this.at,
    this.text,
    this.phase = QuietPhase.counting,
    this.openedAt,
    this.over = false,
    this.rounds = const [],
    this.practiceUntil,
    this.hadRadio = true,
    this.people = const [],
    this.left,
    this.givenUp = const [],
    this.read = false,
  });

  final SecondPinUse use;

  /// Who gets it, fixed when it began. Empty for a moment until then.
  final List<QuietPerson> people;

  /// Those in [people] that the one message hasn't reached, by [whoIs], or
  /// null before the first try.
  final List<String>? left;

  /// Those in [left] that it isn't tried for any more: their channel is gone,
  /// or it was tried for long enough.
  final List<String> givenUp;

  /// Those in [left] that it is still tried for.
  Iterable<String> get open =>
      (left ?? const <String>[]).where((who) => !givenUp.contains(who));

  /// Whether the person has read what was sent while the SOS goes on.
  final bool read;

  /// The person's own words, or null for the usual ones.
  final String? text;

  /// When the second PIN was entered.
  final DateTime at;
  final QuietPhase phase;

  /// When the real PIN was entered after it, or null while it hides.
  final DateTime? openedAt;

  /// Whether the person ended it.
  final bool over;
  final List<QuietRound> rounds;

  /// Set in a practice: until when the second PIN still counts as one.
  final DateTime? practiceUntil;

  /// In a practice: whether a radio was connected to send it.
  final bool hadRadio;

  bool get practice => practiceUntil != null;

  /// Whether it must not show anywhere.
  bool get hidden => openedAt == null;

  /// Whether something of it still has to be sent by this.
  bool get wanted =>
      !practice &&
      !over &&
      (phase == QuietPhase.waiting ||
          phase == QuietPhase.sent &&
              use == SecondPinUse.message &&
              open.isNotEmpty);

  QuietCall copyWith({
    QuietPhase? phase,
    Object? openedAt = _keep,
    bool? over,
    List<QuietRound>? rounds,
    bool? hadRadio,
    List<QuietPerson>? people,
    List<String>? left,
    List<String>? givenUp,
    bool? read,
  }) => QuietCall(
    use: use,
    at: at,
    text: text,
    phase: phase ?? this.phase,
    openedAt: openedAt == _keep ? this.openedAt : openedAt as DateTime?,
    over: over ?? this.over,
    rounds: rounds ?? this.rounds,
    practiceUntil: practiceUntil,
    hadRadio: hadRadio ?? this.hadRadio,
    people: people ?? this.people,
    left: left ?? this.left,
    givenUp: givenUp ?? this.givenUp,
    read: read ?? this.read,
  );

  String encode() => jsonEncode({
    'use': use.name,
    'text': ?text,
    'at': at.millisecondsSinceEpoch,
    'phase': phase.name,
    'opened': ?openedAt?.millisecondsSinceEpoch,
    if (over) 'over': true,
    'practice': ?practiceUntil?.millisecondsSinceEpoch,
    if (!hadRadio) 'radio': false,
    if (read) 'read': true,
    'left': ?left,
    if (givenUp.isNotEmpty) 'given': givenUp,
    'people': [
      for (final p in people) {'name': p.name, 'chat': p.chat},
    ],
    'rounds': [
      for (final r in rounds)
        {
          'at': r.at.millisecondsSinceEpoch,
          'text': r.text,
          'more': r.elsewhere,
          'to': [
            for (final t in r.to)
              {'name': t.name, 'thread': t.thread, 'id': ?t.id},
          ],
        },
    ],
  });

  static QuietCall? decode(String? raw) {
    if (raw == null) return null;
    DateTime? time(Object? ms) =>
        ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return QuietCall(
        use: SecondPinUse.values.byName(json['use']! as String),
        text: json['text'] as String?,
        at: time(json['at'])!,
        phase: QuietPhase.values.byName(json['phase']! as String),
        openedAt: time(json['opened']),
        over: json['over'] == true,
        practiceUntil: time(json['practice']),
        hadRadio: json['radio'] != false,
        read: json['read'] == true,
        left: (json['left'] as List?)?.cast<String>(),
        givenUp: (json['given'] as List? ?? const []).cast<String>(),
        people: [
          for (final p
              in (json['people'] as List? ?? const [])
                  .cast<Map<Object?, Object?>>())
            (name: p['name']! as String, chat: p['chat']! as String),
        ],
        rounds: [
          for (final r
              in (json['rounds']! as List).cast<Map<Object?, Object?>>())
            (
              at: time(r['at'])!,
              text: r['text']! as String,
              elsewhere: r['more']! as int,
              to: [
                for (final t
                    in (r['to']! as List).cast<Map<Object?, Object?>>())
                  (
                    name: t['name']! as String,
                    thread: t['thread']! as String,
                    id: t['id'] as int?,
                  ),
              ],
            ),
        ],
      );
    } on Object {
      return null;
    }
  }
}

const _keep = Object();

/// What is being done about a call at this moment.
enum QuietSending {
  no,

  /// It looks for the position and the radio. It can still be stopped.
  preparing,

  /// It is on its way to the radio, and can't be taken back.
  out,
}

/// The list of who gets calls for help [before] it was changed under the
/// cover. Once the cover is down that one counts again, and [changed] is what
/// the other one said, until the person has decided.
typedef CoveredList = ({SafetyList before, SafetyList? changed});

String _encodeList(CoveredList list) {
  Map<String, Object?> one(SafetyList l) => {
    'main': ?l.main,
    'name': ?l.name,
    'trip': l.trip,
  };
  return jsonEncode({
    'before': one(list.before),
    'changed': ?switch (list.changed) {
      final changed? => one(changed),
      null => null,
    },
  });
}

CoveredList? _decodeList(String? raw) {
  if (raw == null) return null;
  SafetyList one(Object? json) {
    final l = json! as Map<String, Object?>;
    return (
      main: l['main'] as String?,
      name: l['name'] as String?,
      trip: (l['trip']! as List).cast<String>(),
    );
  }

  try {
    final json = jsonDecode(raw) as Map<String, Object?>;
    return (
      before: one(json['before']),
      changed: json['changed'] == null ? null : one(json['changed']),
    );
  } on Object {
    return null;
  }
}

/// The choice, the practice and the call.
final class QuietState {
  const QuietState({
    this.loaded = false,
    this.choice = _noChoice,
    this.practiceUntil,
    this.call,
    this.list,
    this.sending = QuietSending.no,
  });

  /// Not kept: it ends with the app.
  final QuietSending sending;

  /// False until the secure storage was read.
  final bool loaded;
  final QuietChoice choice;

  /// Until when the next use of the second PIN is only a practice.
  final DateTime? practiceUntil;
  final QuietCall? call;

  /// Null while nobody changed the list under the cover.
  final CoveredList? list;

  /// Whether the second PIN calls for help.
  bool get on => choice.use != SecondPinUse.nothing;

  QuietState copyWith({
    bool? loaded,
    QuietChoice? choice,
    Object? practiceUntil = _keep,
    Object? call = _keep,
    Object? list = _keep,
    QuietSending? sending,
  }) => QuietState(
    sending: sending ?? this.sending,
    loaded: loaded ?? this.loaded,
    choice: choice ?? this.choice,
    practiceUntil: practiceUntil == _keep
        ? this.practiceUntil
        : practiceUntil as DateTime?,
    call: call == _keep ? this.call : call as QuietCall?,
    list: list == _keep ? this.list : list as CoveredList?,
  );
}

final quietCallProvider = NotifierProvider<QuietCalls, QuietState>(
  QuietCalls.new,
);

/// Starts, goes on with and remembers the call of the second PIN.
class QuietCalls extends Notifier<QuietState> {
  PinVault get _vault => ref.read(pinVaultProvider);
  DateTime get _now => ref.read(safetyClockProvider)();

  final _loaded = Completer<void>();

  /// Done once the secure storage was read, or couldn't be.
  Future<void> get loaded => _loaded.future;

  /// A PIN that was used before that.
  ({bool second, DateTime at})? _early;

  Timer? _wait;
  Timer? _again;
  Timer? _practiceEnds;
  Timer? _reload;
  bool _sending = false;

  /// How often the tries looked for the position, and when last.
  int _looks = 0;
  DateTime? _lastLook;

  /// Where the phone was when it was found last during this call. In memory
  /// only.
  ({LatLng at, DateTime time})? _place;

  /// When it is tried again, by the phone's clock.
  DateTime? _nextTry;

  /// Fixing who gets the call.
  Future<void> _fixing = Future.value();

  StayAwake get _awake => ref.read(stayAwakeProvider);

  /// When the phone was asked to wake up.
  DateTime? _wakes;

  /// When the repeats of an SOS were last looked at.
  DateTime? _looked;
  bool _repeating = false;
  StreamSubscription<void>? _frames;

  @override
  QuietState build() {
    final awake = _awake..onDue(catchUp);
    ref.onDispose(() {
      unawaited(_frames?.cancel());
      awake.onDue(null);
      for (final t in [_wait, _again, _practiceEnds, _reload]) {
        t?.cancel();
      }
      if (!_loaded.isCompleted) _loaded.complete();
    });
    ref.listen(coverModeProvider, (before, up) {
      if ((before ?? false) && !up) opened();
    });
    // Waiting for a radio: any that comes will do.
    ref.listen(connectionProvider, (before, now) {
      if (now is Connected && before is! Connected) unawaited(_send());
      _follow(now);
    });
    _follow(ref.read(connectionProvider));
    // Without the second PIN there is nothing it could do.
    ref.listen(appPinProvider, (_, pins) {
      if (pins is AsyncData<PinSetup> &&
          !pins.isLoading &&
          !pins.value.hasDuress &&
          state.on) {
        unawaited(setChoice(SecondPinUse.nothing));
      }
    });
    unawaited(Future.microtask(_load));
    return const QuietState();
  }

  Future<void> _load() async {
    if (!ref.mounted) return;
    final QuietChoice choice;
    DateTime? practice;
    QuietCall? call;
    CoveredList? list;
    final bool canOpen;
    try {
      choice = _decodeChoice(await _vault.read(quietChoiceName));
      final until = int.tryParse(await _vault.read(quietPracticeName) ?? '');
      practice = until == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(until);
      call = QuietCall.decode(await _vault.read(quietCallName));
      list = _decodeList(await _vault.read(quietListName));
      // Without the lock or the real PIN nobody could take the cover down.
      // Secure storage can also outlive the app it belonged to.
      canOpen =
          call == null && list == null ||
          parseAppLock(await ref.read(storeProvider).setting(appLockSetting))
                  .enabled &&
              PinRecord.decode(await _vault.read(appPinName)) != null;
    } on MissingPluginException {
      // No secure storage here, so no PINs either.
      if (ref.mounted) state = state.copyWith(loaded: true);
      if (!_loaded.isCompleted) _loaded.complete();
      return;
    } on Object {
      if (!ref.mounted) return;
      if (!_loaded.isCompleted) _loaded.complete();
      _reload = Timer(const Duration(seconds: 3), _load);
      return;
    }
    if (!ref.mounted) return;
    if (!canOpen) call = list = null;
    state = QuietState(
      loaded: true,
      choice: choice,
      practiceUntil: _valid(practice) ? practice : null,
      call: call,
      list: list ?? state.list,
    );
    if (call != null && !call.practice && !call.over && call.people.isEmpty) {
      _fix(call.at);
    }
    _watchPractice();
    final early = _early;
    _early = null;
    if (call != null && call.hidden) {
      if (call.practice) {
        // A practice ends with the app.
        _put(call.copyWith(openedAt: _now));
      } else {
        // The app was closed while it hid, which changes nothing.
        final left = quietWait - _since(call.at);
        if (early == null || early.second) {
          ref.read(coverModeProvider.notifier).raise();
        }
        _awake.hold(_awakeFor);
        if (call.phase == QuietPhase.counting && left > Duration.zero) {
          _wait = Timer(left, _timeUp);
        } else if (call.phase == QuietPhase.counting) {
          _put(call.copyWith(phase: QuietPhase.waiting));
        }
      }
    }
    if (!_loaded.isCompleted) _loaded.complete();
    if (early != null) early.second ? _begin(early.at) : opened();
    _plan();
    unawaited(_send());
  }

  /// The time since [at]. A phone clock that was set back starts it anew.
  Duration _since(DateTime at) {
    final gone = _now.difference(at);
    return gone.isNegative ? Duration.zero : gone;
  }

  bool _valid(DateTime? until) {
    if (until == null) return false;
    final left = until.difference(_now);
    return left > Duration.zero && left <= practiceTime;
  }

  static QuietChoice _decodeChoice(String? raw) {
    if (raw == null) return _noChoice;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return (
        use: SecondPinUse.values.byName(json['use']! as String),
        text: json['text'] as String?,
      );
    } on Object {
      return _noChoice;
    }
  }

  Future<void> _writes = Future.value();

  /// Writes one after the other, in the order they were asked for. What
  /// can't be kept still goes on for as long as the app runs.
  Future<void> _write(String name, String? value) {
    final vault = _vault;
    return _writes = _writes.then((_) async {
      try {
        await (value == null ? vault.delete(name) : vault.write(name, value));
      } on Object {
        // Nothing to say: nobody may learn of it.
      }
    });
  }

  void _put(QuietCall? call) {
    state = state.copyWith(call: call);
    unawaited(_write(quietCallName, call?.encode()));
    _plan();
  }

  void _follow(RadioConnectionState connection) {
    unawaited(_frames?.cancel());
    _frames = connection is Connected
        // Whatever the radio says wakes the phone, and its clock tells what
        // the timers slept through.
        ? connection.sync.session.received.listen((_) => catchUp())
        : null;
  }

  /// Something about the SOS changed, such as when its next round is due.
  /// [sosWatchdogProvider] says so: listening from here would go in circles.
  void sosChanged() {
    if (state.call != null) _plan();
  }

  /// Does now what was due while the phone slept and no timer ran.
  void catchUp() {
    final call = state.call;
    if (call == null || call.over) return;
    if (call.phase == QuietPhase.counting) {
      if (_since(call.at) < quietWait) return;
      _wait?.cancel();
      unawaited(_timeUp());
    } else if (call.wanted) {
      final next = _nextTry;
      if (next != null && !_now.isBefore(next)) unawaited(_send());
    } else if (!call.practice && call.use == SecondPinUse.sos) {
      unawaited(_repeat());
    }
  }

  /// Sends the next round of the SOS when it is due.
  Future<void> _repeat() async {
    final due = _roundDue;
    final looked = _looked;
    if (_repeating || due == null || _now.isBefore(due)) return;
    // Not with every word of a radio that won't take it.
    if (looked != null && _now.difference(looked).abs() < _againFirst) return;
    _looked = _now;
    _repeating = true;
    try {
      _awake.hold(_awakeFor);
      await ref.read(safetyProvider.notifier).repeatIfDue();
    } on Object {
      // The next look tries again.
    } finally {
      _repeating = false;
      if (ref.mounted) {
        _awake.hold(_awakeAfter);
        _plan();
      }
    }
  }

  /// When the SOS is due again, or null when it doesn't repeat.
  DateTime? get _roundDue {
    final safety = ref.read(safetyProvider).value;
    final last = safety?.sosLastSent;
    if (safety == null || !safety.sosRepeating || last == null) return null;
    return last.add(ref.read(sosRepeatProvider));
  }

  bool get _canSend =>
      ref.read(connectionProvider) is Connected ||
      ref.read(othersCanCallProvider);

  /// Asks the phone to wake up for what comes next, since no timer runs
  /// while it sleeps.
  void _plan() {
    final call = state.call;
    DateTime? next;
    if (call != null && !call.over) {
      if (call.phase == QuietPhase.counting) {
        next = call.at.add(quietWait);
      } else if (call.wanted) {
        next = _nextTry;
      } else if (!call.practice && call.use == SecondPinUse.sos) {
        next = _roundDue;
      }
    }
    if (next != null) {
      // Without a radio there is less to wake up for. What is overdue is
      // looked at again after a while.
      final soonest = _now.add(_canSend ? _againFirst : _againRarely);
      final late = !_now.isBefore(next);
      if (call!.phase != QuietPhase.counting &&
          (late || !_canSend) &&
          next.isBefore(soonest)) {
        final planned = _wakes;
        next = planned != null && planned.isAfter(_now) ? planned : soonest;
      }
    }
    if (next == _wakes) return;
    _wakes = next;
    _awake.wakeAt(next);
  }

  /// Fixes who gets the call that began [at], so that nothing done in the
  /// covered app changes it. Adds those chosen now to them.
  void _fix(DateTime at) => _fixing = _fixing.then((_) async {
    try {
      await ref.read(safetyProvider.future);
      // Changed under the cover before, it isn't the person's list.
      final held = state.list;
      final list = held != null && held.changed == null
          ? held.before
          : await ref.read(safetyProvider.notifier).chosen();
      // Those an SOS that goes on went to before are in it as well.
      final went =
          state.call?.use == SecondPinUse.sos &&
              (ref.read(safetyProvider).value?.sosActive ?? false)
          ? (await sosCarriers(ref, rounds: true))[await radioInUseOrLast(ref)]
          : null;
      final found = await _peopleOf(list, went ?? const []);
      final call = ref.mounted ? state.call : null;
      if (call == null || call.at != at) return;
      final known = {for (final p in call.people) whoIs(p.chat)};
      final more = [
        for (final p in found)
          if (!known.contains(whoIs(p.chat))) p,
      ];
      if (more.isNotEmpty) {
        _put(call.copyWith(people: [...call.people, ...more]));
      }
    } on Object {
      // Then it goes to those on the Safety page.
    }
  });

  Future<List<QuietPerson>> _peopleOf(
    SafetyList list,
    List<String> went,
  ) async {
    final store = ref.read(storeProvider);
    // The chats are those of the radio that was in use last.
    final radioKey = await radioInUseOrLast(ref);
    return [
      for (final chat in eachOnce([...chatsOf(list), ...went]))
        (
          name: radioKey == null
              ? threadOf(chat)
              : (await linkTo(
                  store,
                  radioKey,
                  chat,
                  name: chat == list.main ? list.name : null,
                )).title,
          chat: chat,
        ),
    ];
  }

  /// The chats that [kind] goes to, where [now] are those the person chose.
  /// The call of the second PIN goes to those it began with, for as long as
  /// it runs. While it hides, [now] isn't followed: whoever holds the phone
  /// could have changed it. Only an SOS of the covered app's own button goes
  /// to both, for as long as it shows. The one message leaves out whom it has
  /// reached. With [answers] it is whose answer ends the repeats.
  Future<List<String>> peopleFor(
    List<String> now,
    SafetyCall kind, {
    bool answers = false,
  }) async {
    if (!_loaded.isCompleted) {
      await loaded.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    await _fixing;
    final call = ref.mounted ? state.call : null;
    if (call == null || call.practice || call.over || call.people.isEmpty) {
      return now;
    }
    final its = switch (kind) {
      SafetyCall.sos => call.use == SecondPinUse.sos,
      SafetyCall.once => call.use == SecondPinUse.message,
      // Whoever heard of it hears that it is over.
      SafetyCall.allClear => true,
      _ => false,
    };
    if (!its) return now;
    final some = kind == SafetyCall.once && call.left != null;
    final open = call.open.toSet();
    final button =
        kind == SafetyCall.sos &&
        !answers &&
        ref.exists(openedSosProvider) &&
        ref.read(openedSosProvider.notifier).goesOut;
    return eachOnce([
      for (final p in call.people)
        if (!some || open.contains(whoIs(p.chat))) p.chat,
      if (!some && (!call.hidden || button)) ...now,
    ]);
  }

  /// Where the phone was when it was found last during the call that goes
  /// on, and how long ago that was.
  ({LatLng at, Duration age})? get place {
    final call = state.call, place = _place;
    if (place == null || call == null || call.practice || call.over) {
      return null;
    }
    return (at: place.at, age: _since(place.time));
  }

  /// Keeps where the phone was at [time], unless it is known from later.
  void keepPlace(LatLng at, DateTime time) {
    final known = _place;
    if (known == null || !time.isBefore(known.time)) {
      _place = (at: at, time: time);
    }
  }

  /// Looks for the position while the app is in front: with the screen off
  /// the phone may not say it. One it has known for a moment does, as that
  /// needs no look.
  Future<void> _findPlace(DateTime at) async {
    bool still() => ref.mounted && state.call?.at == at;
    try {
      final known = await ref.read(knownPhonePositionProvider)();
      if (!still()) return;
      if (known != null && _since(known.time) < quietTriesFor) {
        keepPlace(known.at, known.time);
        if (_since(known.time) < placeIsNew) return;
      }
      final here = await ref
          .read(allowedPhonePositionProvider)()
          .timeout(const Duration(seconds: 30));
      if (here != null && still()) keepPlace(here, _now);
    } on Object {
      // Each try looks again.
    }
  }

  /// Whether another try may look for the position too.
  bool _mayLook(QuietCall call) {
    final last = _lastLook;
    final soon = _looks < 3 && _since(call.at) < _againRarely;
    if (!soon && last != null && _now.difference(last).abs() < _lookAgain) {
      return false;
    }
    _looks++;
    _lastLook = _now;
    return true;
  }

  /// Who the person had chosen before the list was changed under the cover,
  /// while the cover is down and the real PIN hasn't been used yet.
  SafetyList? get listBefore {
    final held = state.list;
    return held == null || held.changed != null || ref.read(coverModeProvider)
        ? null
        : held.before;
  }

  /// The list is about to be changed under the cover, and was [list].
  void noteListBefore(SafetyList list) {
    final held = state.list;
    if (held != null && held.changed == null) return;
    _putList((before: list, changed: null));
  }

  void _putList(CoveredList? list) {
    state = state.copyWith(list: list);
    unawaited(_write(quietListName, list == null ? null : _encodeList(list)));
  }

  /// The real PIN was used: the person's own list counts again, and what was
  /// made of it waits for them to say so.
  void _giveListBack() {
    final held = state.list;
    if (held == null || held.changed != null) return;
    final safety = ref.read(safetyProvider).value;
    if (safety == null) {
      unawaited(
        ref
            .read(safetyProvider.future)
            .then<void>((_) => ref.mounted ? _giveListBack() : null)
            .catchError((Object _) {}),
      );
      return;
    }
    final changed = safety.list;
    if (sameList(held.before, changed)) return _putList(null);
    final asked = (before: held.before, changed: changed);
    state = state.copyWith(list: asked);
    unawaited(
      ref
          .read(safetyProvider.notifier)
          .putList(held.before)
          .then<void>((_) {
            // Only then: until it is stored, the app could be closed.
            if (ref.mounted && state.list == asked) _putList(asked);
          })
          .catchError((Object _) {}),
    );
  }

  /// The person has seen what was changed under the cover, and takes it over
  /// with [use], or keeps their own list.
  Future<void> decideList({required bool use}) async {
    final changed = state.list?.changed;
    if (changed == null) return;
    if (use) await ref.read(safetyProvider.notifier).putList(changed);
    if (ref.mounted) _putList(null);
  }

  /// Saves what the second PIN does. The caller has checked who is asking.
  Future<void> setChoice(SecondPinUse use, {String? text}) async {
    final own = text?.trim();
    final choice = (
      use: use,
      text: use != SecondPinUse.message || own == null || own.isEmpty
          ? null
          : own,
    );
    state = state.copyWith(choice: choice);
    if (use == SecondPinUse.nothing) await endPractice();
    await _write(
      quietChoiceName,
      use == SecondPinUse.nothing
          ? null
          : jsonEncode({'use': use.name, 'text': ?choice.text}),
    );
  }

  /// Makes the next use of the second PIN a practice, for [practiceTime].
  Future<void> startPractice() async {
    if (!state.on) return;
    final until = _now.add(practiceTime);
    state = state.copyWith(practiceUntil: until);
    _watchPractice();
    await _write(quietPracticeName, '${until.millisecondsSinceEpoch}');
  }

  Future<void> endPractice() async {
    _practiceEnds?.cancel();
    if (state.practiceUntil == null) return;
    state = state.copyWith(practiceUntil: null);
    await _write(quietPracticeName, null);
  }

  void _watchPractice() {
    _practiceEnds?.cancel();
    final until = state.practiceUntil;
    if (until == null) return;
    _practiceEnds = Timer(
      until.difference(_now),
      () => unawaited(endPractice()),
    );
  }

  /// The second PIN was entered, and the cover is up.
  void secondPinUsed() {
    if (!state.loaded) {
      _early = (second: true, at: _now);
      return;
    }
    _begin(_now);
  }

  void _begin(DateTime at) {
    final safety = ref.read(safetyProvider).value;
    final before = state.call;
    if (before != null && !before.over) {
      // Still the same one: it neither starts again nor counts anew.
      if (before.hidden && !before.practice) return;
      if (before.hidden && _valid(before.practiceUntil)) return;
      // With another choice since, it is that one the person wants now.
      final same =
          !state.on ||
          before.use == state.choice.use && before.text == state.choice.text;
      // One message that someone has got is over with: this can be for a new
      // reason, and then all have to hear. But not twice within moments.
      final goesOn =
          same &&
          (before.phase == QuietPhase.waiting ||
              before.phase == QuietPhase.sent &&
                  switch (before.use) {
                    SecondPinUse.sos => safety?.sosRepeating ?? false,
                    _ =>
                      _since(before.rounds.firstOrNull?.at ?? before.at) <
                          _sameCall,
                  });
      if (!before.hidden && !before.practice && goesOn) {
        _put(before.copyWith(openedAt: null, read: false));
        unawaited(_findPlace(before.at));
        // The person may have chosen someone else since.
        return _fix(before.at);
      }
    }
    if (!state.on) return;
    _wait?.cancel();
    _again?.cancel();
    _looks = 0;
    _lastLook = null;
    _place = null;
    _nextTry = null;
    ref.read(failedCallsProvider).clear();
    // Until it is out: no timer runs while the phone sleeps.
    _awake.hold(_awakeFor);
    // With an SOS going on it is no time to practise.
    final until = state.practiceUntil;
    final practice = _valid(until) && !(safety?.sosActive ?? false);
    _put(
      QuietCall(
        use: state.choice.use,
        text: state.choice.text,
        at: at,
        practiceUntil: practice ? until : null,
      ),
    );
    _fix(at);
    if (!practice) unawaited(_findPlace(at));
    unawaited(endPractice());
    final left = quietWait - _since(at);
    _wait = Timer(left.isNegative ? Duration.zero : left, _timeUp);
  }

  Future<void> _timeUp() async {
    // Someone typing the real PIN right now was in time.
    try {
      await ref.read(appPinProvider.notifier).checking?.timeout(_checkLimit);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    } on Object {
      // Then it is late.
    }
    final call = ref.mounted ? state.call : null;
    if (call == null || call.phase != QuietPhase.counting) return;
    if (call.practice) return _rehearse();
    _put(call.copyWith(phase: QuietPhase.waiting));
    await _send();
  }

  /// Sends what waits, if anything can send it.
  Future<void> _send() async {
    final call = state.call;
    if (call == null || !call.wanted || _sending) return;
    if (_isOld(call)) return _giveUp(call.left!);
    if (!_canSend) return _later();
    _sending = true;
    _awake.hold(_awakeFor);
    state = state.copyWith(sending: QuietSending.preparing);
    // Asked when everything is ready: the person may have stopped it.
    bool go() {
      final now = ref.mounted ? state.call : null;
      if (now == null || now.at != call.at || !now.wanted) return false;
      state = state.copyWith(sending: QuietSending.out);
      return true;
    }

    try {
      await ref.read(safetyProvider.future);
      final safety = ref.read(safetyProvider.notifier);
      if (call.use == SecondPinUse.sos) {
        // One that already repeats goes on as it is. One that was answered
        // earlier starts to repeat again.
        final going = ref.read(safetyProvider).value?.sosRepeating ?? false;
        if (!going) {
          await safety.sendSos(go: go, reopen: true, look: _mayLook(call));
        }
      } else {
        await safety.sendHelpOnce(
          call.text,
          go: go,
          again: call.left != null,
          look: _mayLook(call),
        );
      }
      final now = ref.mounted ? state.call : null;
      if (now != null && now.at == call.at && now.phase == QuietPhase.waiting) {
        _put(now.copyWith(phase: QuietPhase.sent));
      }
    } on Object {
      // Tried again below. It is written in no log.
    } finally {
      await _dropGone();
      _sending = false;
      if (ref.mounted) {
        state = state.copyWith(sending: QuietSending.no);
        _awake.hold(_awakeAfter);
        if (state.call?.wanted ?? false) _later();
      }
    }
  }

  /// A radio beside the one in use connected.
  void radioCame() => unawaited(_send());

  /// Tries again after a while, longer the older the call is.
  void _later() {
    final call = state.call!;
    final age = _since(call.at);
    final wait = age < const Duration(seconds: 80)
        ? _againFirst
        : age < const Duration(minutes: 12)
        ? _againLater
        : age < const Duration(hours: 1)
        ? _againRarely
        : call.phase == QuietPhase.waiting
        ? _againNobody
        : _againSome;
    _again?.cancel();
    _nextTry = _now.add(wait);
    _again = Timer(wait, () => unawaited(_send()));
    _plan();
  }

  /// Whether a message that some have got was tried for long enough.
  bool _isOld(QuietCall call) =>
      call.phase == QuietPhase.sent && _since(call.at) >= quietTriesFor;

  /// Stops trying to reach [who].
  void _giveUp(Iterable<String> who) {
    final call = state.call;
    if (call == null) return;
    _put(call.copyWith(givenUp: {...call.givenUp, ...who}.toList()));
  }

  /// Stops trying to reach a channel that no radio of this person has any
  /// more, once someone else has the message.
  Future<void> _dropGone() async {
    final call = ref.mounted ? state.call : null;
    if (call == null || call.phase != QuietPhase.sent || !call.wanted) return;
    try {
      final store = ref.read(storeProvider);
      final radios = await store.watchRadios().first;
      final gone = <String>[];
      for (final p in call.people) {
        final who = whoIs(p.chat);
        if (!p.chat.startsWith('c:') || !call.open.contains(who)) continue;
        final there = [
          for (final r in radios) await chatOn(store, p.chat, r.publicKey),
        ];
        if (there.nonNulls.isEmpty) gone.add(who);
      }
      if (gone.isNotEmpty && ref.mounted && state.call?.at == call.at) {
        _giveUp(gone);
      }
    } on Object {
      // Looked at again after the next try.
    }
  }

  /// A practice: finds out what would go out, and to whom. Nothing in here
  /// can reach a radio.
  Future<void> _rehearse() async {
    final call = state.call!;
    final hadRadio = _canSend;
    var rounds = const <QuietRound>[];
    try {
      await ref.read(safetyProvider.future);
      final plan = await ref
          .read(safetyProvider.notifier)
          .rehearse(own: call.use == SecondPinUse.message ? call.text : null);
      final radioKey = ref.read(radioKeyProvider);
      final sends = [
        for (final t in plan.threads) (thread: t, messageId: null as int?),
      ];
      rounds = [
        (
          at: _now,
          text: plan.text,
          to: await _named(radioKey, sends),
          elsewhere: 0,
        ),
      ];
    } on Object {
      // It still says that the time was up.
    }
    final now = ref.mounted ? state.call : null;
    if (now == null || now.at != call.at || !now.practice) return;
    if (now.phase != QuietPhase.counting) return;
    _put(
      now.copyWith(phase: QuietPhase.sent, rounds: rounds, hadRadio: hadRadio),
    );
  }

  Future<List<QuietRecipient>> _named(
    String? radioKey,
    List<CheckInSend> sends,
  ) async {
    final store = ref.read(storeProvider);
    return [
      for (final s in sends)
        (
          name: radioKey == null
              ? s.thread
              : (await linkTo(
                  store,
                  radioKey,
                  s.thread,
                  name: ref.read(safetyProvider).value?.targetName,
                )).title,
          thread: s.thread,
          id: s.messageId,
        ),
    ];
  }

  Future<void> _noting = Future.value();

  /// Notes a round of a call for help that [Safety] sent, when it belongs to
  /// this: first what the radio in use sent, and again with [elsewhere] once
  /// the others are done. [once] tells the one message from an SOS.
  void noteRound({
    required DateTime at,
    required String? radioKey,
    required String text,
    required bool once,
    required List<CheckInSend> sends,
    ReachedElsewhere elsewhere = nobodyElsewhere,
  }) {
    final call = state.call;
    if (call == null ||
        call.practice ||
        call.over ||
        once != (call.use == SecondPinUse.message) ||
        call.phase != QuietPhase.waiting && call.phase != QuietPhase.sent) {
      return;
    }
    final tried = once && call.left != null
        ? call.open.toList()
        : [for (final p in call.people) whoIs(p.chat)];
    final ids = {for (final s in sends) whoIs(s.thread): s.messageId};
    final reached = {
      for (final MapEntry(:key, :value) in ids.entries)
        if (value != null) key,
      ...elsewhere.threads.map(whoIs),
    };
    // At once: the same call must not go out a second time.
    _put(
      call.copyWith(
        phase: QuietPhase.sent,
        left: once
            ? [
                for (final who in call.left ?? tried)
                  if (!reached.contains(who)) who,
              ]
            : null,
      ),
    );
    _noting = _noting.then((_) async {
      try {
        final others = [
          for (final s in sends)
            if (!tried.contains(whoIs(s.thread))) s,
        ];
        final to = [
          for (final p in call.people)
            if (tried.contains(whoIs(p.chat)))
              (name: p.name, thread: p.chat, id: ids[whoIs(p.chat)]),
          ...await _named(radioKey, others),
        ];
        final now = ref.mounted ? state.call : null;
        if (now == null || now.at != call.at) return;
        final rounds = [...now.rounds];
        final known = rounds.indexWhere((r) => r.at == at && r.text == text);
        if (known < 0) {
          rounds.add((at: at, text: text, to: to, elsewhere: elsewhere.count));
          if (rounds.length > _maxRounds) rounds.removeAt(1);
        } else if (elsewhere.count > 0) {
          final r = rounds[known];
          rounds[known] = (
            at: r.at,
            text: r.text,
            to: r.to,
            elsewhere: elsewhere.count,
          );
        }
        _put(now.copyWith(rounds: rounds));
      } on Object {
        // What was sent matters more than the note of it.
      }
    });
  }

  /// The person ended the SOS, so nothing of it may start again.
  void noteEnded() {
    final call = state.call;
    if (call == null || call.hidden || call.over) return;
    _again?.cancel();
    _nextTry = null;
    _put(
      call.read || call.phase == QuietPhase.waiting && call.rounds.isEmpty
          ? null
          : call.copyWith(over: true),
    );
  }

  /// The real PIN was entered. In time, it takes the call back and leaves no
  /// trace. Later, it shows what is going on.
  void opened() {
    if (!state.loaded) {
      _early = (second: false, at: _now);
      return;
    }
    _giveListBack();
    final call = state.call;
    if (call == null || !call.hidden) return;
    if (call.phase == QuietPhase.counting) {
      _wait?.cancel();
      _awake.hold(Duration.zero);
      return _put(
        call.practice
            ? call.copyWith(phase: QuietPhase.cancelled, openedAt: _now)
            : null,
      );
    }
    _put(call.copyWith(openedAt: _now));
  }

  /// The person has read what was sent, or stops what still waits.
  void dismiss() {
    final call = state.call;
    if (call == null || call.hidden) return;
    // Too late to take it back. In a moment it says who got it.
    if (call.wanted && state.sending == QuietSending.out) return;
    _again?.cancel();
    _nextTry = null;
    // What may have gone out on another network mustn't go out again.
    if (!call.practice && call.use == SecondPinUse.message) {
      unawaited(ref.read(safetyProvider.notifier).forgetMessage());
    }
    // While the SOS goes on, this still knows who gets it.
    final goesOn =
        !call.practice &&
        !call.over &&
        call.use == SecondPinUse.sos &&
        call.phase == QuietPhase.sent &&
        (ref.read(safetyProvider).value?.sosActive ?? false);
    _put(goesOn ? call.copyWith(read: true) : null);
  }
}

/// Whether nothing at all may be announced: the cover hides a call for help,
/// and an answer could come from anyone and in any chat.
final quietHushProvider = Provider<bool>(
  (ref) =>
      ref.watch(coverModeProvider) &&
      ref.watch(quietCallProvider.select((q) => q.call?.hidden ?? false)),
);

/// The call the person may see now, or null. Never while it hides.
final quietReportProvider = Provider<QuietCall?>((ref) {
  if (ref.watch(coverModeProvider)) return null;
  final call = ref.watch(quietCallProvider.select((q) => q.call));
  return call == null || call.hidden || call.read ? null : call;
});

/// An SOS sent from the covered app itself, by its own button: when, and how
/// often one had been sent before. With [beside] another one hides behind it.
typedef OpenedSos = ({DateTime since, int before, bool beside});

/// The SOS buttons go through here. Under the cover, an SOS that was going on
/// before never shows, and can't be ended.
final openedSosProvider = NotifierProvider<OpenedSosButtons, OpenedSos?>(
  OpenedSosButtons.new,
);

class OpenedSosButtons extends Notifier<OpenedSos?> {
  @override
  OpenedSos? build() {
    ref.listen(coverModeProvider, (_, _) => state = null);
    return null;
  }

  bool _sending = false;

  /// Whether an SOS of this button is going on.
  bool get goesOut => _sending || state != null;

  /// Sends an SOS, or sends it again, because its button was held.
  Future<bool> send() async {
    _sending = true;
    try {
      return await _send();
    } finally {
      _sending = false;
    }
  }

  Future<bool> _send() async {
    final safety = ref.read(safetyProvider.notifier);
    if (!ref.read(coverModeProvider) || state != null) return safety.sendSos();
    final before = ref.read(safetyProvider).value ?? const SafetyState();
    final call = ref.read(quietCallProvider).call;
    final opened = (
      since: ref.read(safetyClockProvider)(),
      before: before.sosSends,
      beside: before.sosActive || (call != null && !call.practice),
    );
    await safety.reopenSos();
    final home = await safety.sendSos();
    if (ref.mounted && ref.read(coverModeProvider)) state ??= opened;
    return home;
  }

  /// Ends the SOS that shows. When another one hides behind it, that one goes
  /// on and nobody is told that it is over: only the real PIN can end it.
  Future<bool> end({required bool allClear}) async {
    final call = ref.read(quietCallProvider).call;
    // The second PIN can have been used after the button.
    final hides = call != null && call.hidden && !call.practice;
    if (ref.read(coverModeProvider) && (hides || (state?.beside ?? true))) {
      state = null;
      return true;
    }
    final home = await ref
        .read(safetyProvider.notifier)
        .endSos(allClear: allClear);
    if (ref.mounted) state = null;
    return home;
  }
}

/// [SafetyState] as the screen may show it. Every page, banner, widget and
/// refusal that would tell of an SOS looks here, not at [safetyProvider].
final shownSafetyProvider = Provider<SafetyState>((ref) {
  final safety = ref.watch(safetyProvider).value ?? const SafetyState();
  if (!safety.sosActive) return safety;
  SafetyState without() => safety.copyWith(
    sosSince: null,
    sosLastSent: null,
    sosSends: 0,
    sosAnsweredBy: null,
  );
  if (!ref.watch(coverModeProvider)) {
    // At the lock it isn't known for a moment whether this SOS hides.
    final unsure =
        !ref.watch(quietCallProvider.select((q) => q.loaded)) &&
        ref.watch(
          appLockProvider.select((l) => !l.loaded || l.enabled && l.locked),
        );
    return unsure ? without() : safety;
  }
  final opened = ref.watch(openedSosProvider);
  if (opened == null) return without();
  final sends = safety.sosSends - opened.before;
  return safety.copyWith(
    sosSince: opened.since,
    sosSends: sends < 1 ? 1 : sends,
  );
});

/// Whether the second PIN can be used at all: it opens the lock, and only
/// the PIN pad asks for it.
final secondPinWorksProvider = Provider<bool>((ref) {
  final lock = ref.watch(appLockProvider);
  final pins = ref.watch(appPinProvider).value;
  return lock.enabled &&
      lock.method != LockMethod.phone &&
      (pins?.hasPin ?? false) &&
      (pins?.hasDuress ?? false);
});

/// What was made of the list of who gets calls for help under the cover, for
/// the person to decide about. Null when there is nothing to decide, and
/// never while the cover is up.
final changedListProvider = Provider<SafetyList?>(
  (ref) => ref.watch(coverModeProvider)
      ? null
      : ref.watch(quietCallProvider.select((q) => q.list?.changed)),
);
