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

import '../data/data.dart';
import '../radio/radio.dart';
import 'app_lock.dart';
import 'app_pin.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'heard_twice.dart' show sameSecret;
import 'notifications.dart' show chatLinkFor;
import 'safety.dart';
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

/// How soon to try again what the radio wouldn't take, and how soon after
/// that.
const _againFirst = Duration(seconds: 20);
const _againLater = Duration(minutes: 1);

/// How soon after many tries. Each one looks for the position, which the
/// phone may show with a sign of its own.
const _againRarely = Duration(minutes: 5);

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
/// was entered. [secret] is the channel's key in hex: its place in the radio
/// can be given to another channel.
typedef QuietPerson = ({String name, String thread, String? secret});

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
    this.read = false,
  });

  final SecondPinUse use;

  /// Who gets it, fixed when it began. Empty for a moment until then.
  final List<QuietPerson> people;

  /// The threads of those in [people] that the one message hasn't reached,
  /// or null before the first try.
  final List<String>? left;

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
              (left?.isNotEmpty ?? false));

  QuietCall copyWith({
    QuietPhase? phase,
    Object? openedAt = _keep,
    bool? over,
    List<QuietRound>? rounds,
    bool? hadRadio,
    List<QuietPerson>? people,
    List<String>? left,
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
    'people': [
      for (final p in people)
        {'name': p.name, 'thread': p.thread, 'key': ?p.secret},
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
        people: [
          for (final p
              in (json['people'] as List? ?? const [])
                  .cast<Map<Object?, Object?>>())
            (
              name: p['name']! as String,
              thread: p['thread']! as String,
              secret: p['key'] as String?,
            ),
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

/// The choice, the practice and the call.
final class QuietState {
  const QuietState({
    this.loaded = false,
    this.choice = _noChoice,
    this.practiceUntil,
    this.call,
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

  /// Whether the second PIN calls for help.
  bool get on => choice.use != SecondPinUse.nothing;

  QuietState copyWith({
    bool? loaded,
    QuietChoice? choice,
    Object? practiceUntil = _keep,
    Object? call = _keep,
    QuietSending? sending,
  }) => QuietState(
    sending: sending ?? this.sending,
    loaded: loaded ?? this.loaded,
    choice: choice ?? this.choice,
    practiceUntil: practiceUntil == _keep
        ? this.practiceUntil
        : practiceUntil as DateTime?,
    call: call == _keep ? this.call : call as QuietCall?,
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
  int _tries = 0;

  /// When it is tried again, by the phone's clock.
  DateTime? _nextTry;

  /// Fixing who gets the call.
  Future<void> _fixing = Future.value();

  /// Which of a call's people each chat of the radio in use stands for.
  final _standsFor = <String, String>{};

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
    final bool canOpen;
    try {
      choice = _decodeChoice(await _vault.read(quietChoiceName));
      final until = int.tryParse(await _vault.read(quietPracticeName) ?? '');
      practice = until == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(until);
      call = QuietCall.decode(await _vault.read(quietCallName));
      // Without the lock or the real PIN nobody could take the cover down.
      // Secure storage can also outlive the app it belonged to.
      canOpen =
          call == null ||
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
    if (call != null && !canOpen) call = null;
    state = QuietState(
      loaded: true,
      choice: choice,
      practiceUntil: _valid(practice) ? practice : null,
      call: call,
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
      final safety = await ref.read(safetyProvider.future);
      final found = await _peopleOf(safety.recipients);
      final call = ref.mounted ? state.call : null;
      if (call == null || call.at != at) return;
      bool known(QuietPerson p) => call.people.any(
        (q) => p.secret == null || q.secret == null
            ? p.thread == q.thread
            : p.secret == q.secret,
      );
      final more = [
        for (final p in found)
          if (!known(p)) p,
      ];
      if (more.isNotEmpty) {
        _put(call.copyWith(people: [...call.people, ...more]));
      }
    } on Object {
      // Then it goes to those on the Safety page.
    }
  });

  Future<List<QuietPerson>> _peopleOf(List<String> threads) async {
    final store = ref.read(storeProvider);
    var radioKey = ref.read(radioKeyProvider);
    if (radioKey == null) {
      // The chats are those of the radio that was in use last.
      final last = await store.setting(ConnectionController.lastRadioSetting);
      radioKey = last == null
          ? null
          : (jsonDecode(last) as Map)['radioKey'] as String?;
    }
    final channels = radioKey == null
        ? const <Channel>[]
        : await store.channels(radioKey);
    return [
      for (final thread in threads)
        (
          name: radioKey == null
              ? thread
              : (await chatLinkFor(store, radioKey, thread)).title,
          thread: thread,
          secret: switch (channels
              .where((c) => Threads.channel(c.slot) == thread)
              .firstOrNull) {
            final channel? => toHex(channel.secret),
            null => null,
          },
        ),
    ];
  }

  /// The chats of the radio in use that a call goes to, where [now] are
  /// those on the Safety page. While the call hides, that list isn't
  /// followed: whoever holds the phone could have changed it. Only an SOS of
  /// the covered app's own button goes to both, for as long as it shows.
  /// [once] is for the one message, which leaves out whom it has reached.
  /// With [answers] it is whose answer ends the repeats.
  Future<List<String>> peopleFor(
    List<String> now, {
    bool once = false,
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
    final left = once ? call.left : null;
    final radioKey = ref.read(radioKeyProvider);
    final channels = radioKey == null
        ? const <Channel>[]
        : await ref.read(storeProvider).channels(radioKey);
    final chats = <String>{};
    for (final p in call.people) {
      if (left != null && !left.contains(p.thread)) continue;
      final secret = p.secret;
      final chat = secret == null
          ? p.thread
          : switch (channels
                .where((c) => sameSecret(c.secret, fromHex(secret)))
                .firstOrNull) {
              final channel? => Threads.channel(channel.slot),
              null => null, // deleted
            };
      if (chat == null) continue;
      _standsFor[chat] = p.thread;
      chats.add(chat);
    }
    final button =
        !once &&
        !answers &&
        ref.exists(openedSosProvider) &&
        ref.read(openedSosProvider.notifier).goesOut;
    if (left == null && (!call.hidden || button)) chats.addAll(now);
    return chats.toList();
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
      final goesOn =
          before.wanted ||
          before.use == SecondPinUse.sos &&
              before.phase == QuietPhase.sent &&
              (safety?.sosRepeating ?? false);
      if (!before.hidden && !before.practice && goesOn) {
        _put(before.copyWith(openedAt: null, read: false));
        // The person may have chosen someone else since.
        return _fix(before.at);
      }
    }
    if (!state.on) return;
    _wait?.cancel();
    _again?.cancel();
    _tries = 0;
    _nextTry = null;
    _standsFor.clear();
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
    if (!_canSend) {
      // A radio beside the one in use can come without a sign of it here.
      return _later(_againLater);
    }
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
        if (!going) await safety.sendSos(go: go, reopen: true);
      } else {
        await safety.sendHelpOnce(call.text, go: go, again: call.left != null);
      }
      final now = ref.mounted ? state.call : null;
      if (now != null && now.at == call.at && now.phase == QuietPhase.waiting) {
        _put(now.copyWith(phase: QuietPhase.sent));
      }
    } on Object {
      // Tried again below. It is written in no log.
    } finally {
      _sending = false;
      if (ref.mounted) {
        state = state.copyWith(sending: QuietSending.no);
        _awake.hold(_awakeAfter);
        if (state.call?.wanted ?? false) {
          _tries++;
          _later(
            _tries <= 3
                ? _againFirst
                : _tries <= 13
                ? _againLater
                : _againRarely,
          );
        }
      }
    }
  }

  void _later(Duration wait) {
    _again?.cancel();
    _nextTry = _now.add(wait);
    _again = Timer(wait, () => unawaited(_send()));
    _plan();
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
              : (await chatLinkFor(store, radioKey, s.thread)).title,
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
    final tried = once
        ? call.left ?? [for (final p in call.people) p.thread]
        : [for (final p in call.people) p.thread];
    final ids = {
      for (final s in sends) _standsFor[s.thread] ?? s.thread: s.messageId,
    };
    final reached = {
      for (final MapEntry(:key, :value) in ids.entries)
        if (value != null) key,
      for (final t in elsewhere.threads) _standsFor[t] ?? t,
    };
    // At once: the same call must not go out a second time.
    _put(
      call.copyWith(
        phase: QuietPhase.sent,
        left: once
            ? [
                for (final t in tried)
                  if (!reached.contains(t)) t,
              ]
            : null,
      ),
    );
    _noting = _noting.then((_) async {
      try {
        final others = [
          for (final s in sends)
            if (!tried.contains(_standsFor[s.thread] ?? s.thread)) s,
        ];
        final to = [
          for (final p in call.people)
            if (tried.contains(p.thread))
              (name: p.name, thread: p.thread, id: ids[p.thread]),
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
