/// What a repeater's or room server's clock says now.
///
/// There is one reading for each repeater and radio: what its clock said,
/// and when this phone heard it. Every answer that tells the time renews it,
/// whichever page asked: a login, and the commands `clock`, `clock sync` and
/// `time <seconds>`. From then on the app counts along. Readings are kept in
/// memory only.
///
/// A reading is dropped when it can't be right any more: the repeater
/// restarted since, or it refused to go back to a time the reading has not
/// reached. A repeater without a clock battery starts again in May 2024, so
/// such a date is shown like any other.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'auto_send.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'radios.dart';
import 'remote_busy.dart';
import 'repeater_command_line.dart';
import 'repeater_logins.dart';
import 'safety.dart' show safetyClockProvider;

/// What a repeater's clock said, and when that was heard. An answer gives
/// whole minutes or seconds and takes a while to arrive, so what the clock
/// said at [heardAt] lies somewhere from [earliest] to [latest].
final class ClockReading {
  const ClockReading({
    required this.heardAt,
    required this.earliest,
    required this.latest,
  });

  final DateTime heardAt;
  final DateTime earliest;
  final DateTime latest;

  /// Whether it can be counted on at [now]. Not when this phone's clock was
  /// set back since, as nobody knows how long ago it was heard.
  bool holdsAt(DateTime now) =>
      heardAt.difference(now) <= const Duration(minutes: 1);

  /// The repeater's time at [now], as near as it is known.
  DateTime at(DateTime now) =>
      earliest.add(latest.difference(earliest) ~/ 2).add(_age(now));

  /// How far the clock is ahead of [now] (negative: behind), when that is
  /// more than [limit] for certain. Null otherwise.
  Duration? offBy(DateTime now, {required Duration limit}) {
    final low = earliest.add(_age(now)).difference(now);
    final high = latest.add(_age(now)).difference(now);
    if (low <= limit && high >= -limit) return null;
    final seconds = at(now).difference(now).inMilliseconds / 1000;
    return Duration(seconds: seconds.round());
  }

  /// Whether the clock has certainly not reached [time] by [now].
  bool isBefore(DateTime time, DateTime now) =>
      latest.add(_age(now)).isBefore(time);

  Duration _age(DateTime now) => now.difference(heardAt);
}

final _clockText = RegExp(
  r'^(\d{1,2}):(\d{2})(?::(\d{2}))?\s*-\s*(\d{1,2})/(\d{1,2})/(\d{4})\s*UTC$',
  caseSensitive: false,
);

/// Reads a repeater's answer to `clock`: `14:03 - 1/1/2027 UTC`, with the
/// day before the month. Null for anything else.
({DateTime time, bool seconds})? readClockText(String text) {
  final m = _clockText.firstMatch(text.trim());
  if (m == null) return null;
  final [hour, minute, second, day, month, year] = [
    for (var i = 1; i <= 6; i++) int.parse(m[i] ?? '0'),
  ];
  if (hour > 23 || minute > 59 || second > 59 || year < 1970) return null;
  final time = DateTime.utc(year, month, day, hour, minute, second);
  // A day or month that doesn't exist rolls over into another one.
  if (time.month != month || time.day != day) return null;
  return (time: time, seconds: m[3] != null);
}

/// What a command does with the repeater's clock.
sealed class ClockCommand {
  const ClockCommand();

  /// Reads [command] as it was sent at [sentAt], in seconds since 1970. Null
  /// when it has nothing to do with the clock.
  static ClockCommand? of(String command, int sentAt) {
    final text = command.replaceFirst(_anyTag, '').trim();
    if (text == 'clock') return const AsksClock();
    // The repeater takes the time the command was sent.
    if (text == 'clock sync') return SetsClock(_fromSeconds(sentAt));
    if (text == 'reboot' || text == 'clkreboot') return const Restarts();
    final seconds = int.tryParse(
      RegExp(r'^time +(\d{1,10})$').firstMatch(text)?[1] ?? '',
    );
    if (seconds == null || seconds == 0 || seconds > 0xFFFFFFFF) return null;
    return SetsClock(_fromSeconds(seconds));
  }
}

/// Asks what the time is.
final class AsksClock extends ClockCommand {
  const AsksClock();
}

/// Sets the clock to [to].
final class SetsClock extends ClockCommand {
  const SetsClock(this.to);

  final DateTime to;
}

/// Restarts the repeater, after which its clock may say anything.
final class Restarts extends ClockCommand {
  const Restarts();
}

/// Any two characters and a bar, which the repeater puts before its answer.
final _anyTag = RegExp(r'^..\|');

DateTime _fromSeconds(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

/// A command that went out and may still be answered.
typedef _Sent = ({String? tag, ClockCommand? does, DateTime at});

/// How a repeater is known here: by the radio that reaches it and the start
/// of its own key, which is all some answers carry.
typedef RepeaterPlace = ({String radio, String server});

RepeaterPlace _placeOf(String radioKey, String publicKey) =>
    (radio: radioKey, server: publicKey.toLowerCase().substring(0, 12));

/// Listens to every connected radio and keeps the readings. It runs as long
/// as the app, so an answer counts whichever page asked.
final repeaterClocksProvider =
    NotifierProvider<RepeaterClocks, Map<RepeaterPlace, ClockReading>>(
      RepeaterClocks.new,
    );

class RepeaterClocks extends Notifier<Map<RepeaterPlace, ClockReading>> {
  final _listening = <MeshSync, List<StreamSubscription<Object>>>{};
  final _sent = <RepeaterPlace, List<_Sent>>{};

  @override
  Map<RepeaterPlace, ClockReading> build() {
    ref
      ..listen(connectionProvider, (_, _) => _follow())
      ..listen(otherRadiosProvider, (_, _) => _follow())
      ..onDispose(() {
        _listening.keys.toList().forEach(_leave);
        _sent.clear();
      });
    _follow();
    return const {};
  }

  DateTime _now() => ref.read(safetyClockProvider)();

  void _follow() {
    final inUse = ref.read(connectionProvider);
    final live = {
      if (inUse is Connected) inUse.sync,
      for (final r in ref.read(otherRadiosProvider)) ?r.sync,
    };
    _listening.keys.where((s) => !live.contains(s)).toList().forEach(_leave);
    for (final sync in live) {
      _listening[sync] ??= [
        sync.session.pushes.listen((push) => _pushed(sync, push)),
        sync.commandsSent.listen((c) => _commandSent(sync, c)),
        sync.incoming.listen((m) => _heard(sync, m)),
      ];
    }
  }

  void _leave(MeshSync sync) {
    for (final s in _listening.remove(sync) ?? const []) {
      unawaited(s.cancel());
    }
  }

  void _pushed(MeshSync sync, Object push) {
    final radioKey = sync.radio?.key;
    if (radioKey == null) return;
    switch (push) {
      case LoginSucceeded(:final serverPrefix, serverTime: final seconds?)
          when seconds > 0:
        final time = _fromSeconds(seconds);
        _keep((
          radio: radioKey,
          server: toHex(serverPrefix),
        ), ClockReading(heardAt: _now(), earliest: time, latest: time));
      case StatusResponse(:final serverPrefix, :final data):
        final up = ServerStatus.parse(data)?.upTimeSeconds;
        final place = (radio: radioKey, server: toHex(serverPrefix));
        final reading = state[place];
        // Running for less time than the reading is old: it restarted.
        if (up != null &&
            reading != null &&
            Duration(seconds: up) < _now().difference(reading.heardAt)) {
          _drop(place);
        }
      default:
    }
  }

  void _commandSent(MeshSync sync, CommandSent command) {
    final radioKey = sync.radio?.key;
    if (radioKey == null) return;
    final place = _placeOf(radioKey, command.server);
    final does = ClockCommand.of(command.text, command.sentAt);
    if (does is Restarts) _drop(place);
    final tag = _anyTag.stringMatch(command.text);
    (_sent[place] ??= []).add((tag: tag, does: does, at: _now()));
  }

  void _heard(MeshSync sync, Message m) {
    final radioKey = sync.radio?.key;
    if (radioKey == null ||
        m.outgoing ||
        m.textType != TextType.cliData.value ||
        !m.thread.startsWith('d:') ||
        m.thread.length < 14) {
      return;
    }
    final place = _placeOf(radioKey, m.thread.substring(2));
    final now = _now();
    final sent = _sent[place] ?? <_Sent>[]
      ..removeWhere((s) => now.difference(s.at).abs() > lateReplyWindow);
    final tagged = sent
        .where((s) => s.tag != null && m.body.startsWith(s.tag!))
        .firstOrNull;
    final text = tagged == null ? m.body : m.body.substring(3);
    // An answer to a question this app didn't ask just now.
    if (tagged == null && splitTag(text).tag != null) return;
    final question = tagged ?? _untagged(sent, text);
    if (question == null) return;
    sent.remove(question);
    switch (question.does) {
      case AsksClock():
        final said = readClockText(text);
        if (said == null) return;
        _keep(place, _reading(said, question.at, now));
      case SetsClock(:final to):
        if (text.contains('backwards')) {
          // It is past that time already, so a reading from before is wrong.
          if (state[place]?.isBefore(to, now) ?? false) _drop(place);
        } else if (RegExp(r'^OK\b', caseSensitive: false).hasMatch(text)) {
          _keep(place, _afterSetting(to, text, question.at, now));
        }
      case Restarts() || null:
    }
  }

  /// Which question an answer without a tag belongs to, for firmware that
  /// gives none back. It has to read like the answer, and a bare OK could
  /// belong to any of several.
  static _Sent? _untagged(List<_Sent> sent, String text) {
    if (sent.isEmpty) return null;
    if (readClockText(text) != null) {
      return sent.where((s) => s.does is AsksClock).firstOrNull;
    }
    if (RegExp(
      r'^\(?(OK|ERR)\b.*\bclock\b',
      caseSensitive: false,
    ).hasMatch(text)) {
      return sent.where((s) => s.does is SetsClock).firstOrNull;
    }
    if (sent.length == 1) return sent.single;
    // It answered one of them, most likely the first that isn't about the
    // clock. Which one doesn't matter as long as it is never the clock's.
    return sent.where((s) => s.does == null).firstOrNull;
  }

  static ClockReading _reading(
    ({DateTime time, bool seconds}) said,
    DateTime asked,
    DateTime heard,
  ) {
    final way = _way(asked, heard);
    return ClockReading(
      heardAt: heard,
      earliest: said.time,
      latest: said.time
          .add(said.seconds ? Duration.zero : const Duration(seconds: 59))
          .add(way),
    );
  }

  /// The reading after the clock was set to [to]. What the answer says
  /// counts for more when the two are minutes apart.
  static ClockReading _afterSetting(
    DateTime to,
    String text,
    DateTime asked,
    DateTime heard,
  ) {
    final set = ClockReading(
      heardAt: heard,
      earliest: to,
      latest: to.add(_way(asked, heard)),
    );
    final colon = text.indexOf(': ');
    final said = colon < 0 ? null : readClockText(text.substring(colon + 2));
    if (said == null) return set;
    final reading = _reading(said, asked, heard);
    const near = Duration(minutes: 1);
    final agree =
        !reading.latest.add(near).isBefore(set.earliest) &&
        !reading.earliest.subtract(near).isAfter(set.latest);
    return agree ? set : reading;
  }

  /// How long a question and its answer were under way.
  static Duration _way(DateTime asked, DateTime heard) =>
      heard.isBefore(asked) ? Duration.zero : heard.difference(asked);

  void _keep(RepeaterPlace place, ClockReading reading) =>
      state = {...state, place: reading};

  void _drop(RepeaterPlace place) {
    if (!state.containsKey(place)) return;
    state = {
      for (final e in state.entries)
        if (e.key != place) e.key: e.value,
    };
  }
}

/// A repeater as one of the radios reaches it.
typedef RepeaterOnRadio = ({String radioKey, String publicKey});

/// The clock reading of a repeater, or null when its time isn't known. Under
/// the cover it never is.
final clockReadingProvider = Provider.autoDispose
    .family<ClockReading?, RepeaterOnRadio>((ref, id) {
      if (ref.watch(coverModeProvider)) return null;
      final place = _placeOf(id.radioKey, id.publicKey);
      return ref.watch(repeaterClocksProvider.select((all) => all[place]));
    });

/// Whether the clock of the repeater with this public key is set after each
/// login.
final clockSwitchProvider = AsyncNotifierProvider.autoDispose
    .family<ClockSwitch, bool, String>(ClockSwitch.new);

class ClockSwitch extends AsyncNotifier<bool> {
  ClockSwitch(this.publicKey);

  final String publicKey;

  @override
  Future<bool> build() =>
      syncsClockAfterLogin(ref.watch(storeProvider), publicKey);

  Future<void> set({required bool on}) {
    state = AsyncData(on);
    return setSyncClockAfterLogin(ref.read(storeProvider), publicKey, on: on);
  }
}

/// What is going on with a repeater's clock on its page.
enum ClockWork {
  idle,

  /// Waiting for it to say the time.
  asking,

  /// Waiting for it to take a new time.
  setting,

  /// The last question got no answer.
  noAnswer,

  /// The radio could not send the last question.
  notSent,
}

/// Asks the repeater with this public key for its time, and sets it.
final clockWorkProvider = NotifierProvider.autoDispose
    .family<ClockWorker, ClockWork, String>(ClockWorker.new);

class ClockWorker extends Notifier<ClockWork> {
  ClockWorker(this.publicKey);

  final String publicKey;
  Future<ClockSyncResult>? _setting;

  @override
  ClockWork build() => ClockWork.idle;

  bool get _known {
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null) return false;
    final id = (radioKey: radioKey, publicKey: publicKey);
    final now = ref.read(safetyClockProvider)();
    return ref.read(clockReadingProvider(id))?.holdsAt(now) ?? false;
  }

  /// Whether the app may ask without being told to.
  bool get _mayAsk =>
      ref.mounted &&
      !_known &&
      ref.read(connectionProvider) is Connected &&
      // Anyone else may not run commands, and would get no answer.
      ref.read(serverRolesProvider)[publicKey] == ServerRole.admin &&
      !ref.read(coverModeProvider) &&
      !ref.read(remoteBusyProvider);

  /// Asks once for a page that just opened, unless the time is known or
  /// something more important is going on.
  Future<void> askOnOpening() async {
    if (!_mayAsk) return;
    if (await autoSendHold(ref) != null || !_mayAsk) return;
    await ask();
  }

  /// Sends one `clock` command and waits for the answer.
  Future<void> ask() async {
    if (state == ClockWork.asking || state == ClockWork.setting) return;
    final provider = repeaterCommandLineProvider(publicKey);
    // Listened to, so that it stays while the answer is on its way.
    final keep = ref.listen(provider, (_, _) {});
    try {
      final line = ref.read(provider);
      if (line == null) {
        state = ClockWork.notSent;
        return;
      }
      state = ClockWork.asking;
      final reply = await line.ask('clock');
      if (!ref.mounted || state != ClockWork.asking) return;
      state = switch (reply) {
        CommandAnswered() => ClockWork.idle,
        CommandNoReply() => ClockWork.noAnswer,
        CommandNotSent() => ClockWork.notSent,
      };
    } finally {
      keep.close();
    }
  }

  /// Sets the clock from this phone's. Only one goes out at a time.
  Future<ClockSyncResult> set(MeshSync sync) =>
      _setting ??= _set(sync).whenComplete(() => _setting = null);

  Future<ClockSyncResult> _set(MeshSync sync) async {
    state = ClockWork.setting;
    final result = await syncRepeaterClock(
      sync,
      ref.read(storeProvider),
      PublicKey.fromHex(publicKey),
      now: ref.read(safetyClockProvider)(),
      wait: ref.read(clockReplyWaitProvider),
    );
    if (!ref.mounted) return result;
    final doubt = ref.read(loginDoubtProvider(publicKey).notifier);
    switch (result) {
      case ClockSyncResult.noReply:
        doubt.missed();
      case ClockSyncResult.set || ClockSyncResult.backwards:
        doubt.answered();
      case ClockSyncResult.failed || ClockSyncResult.notSent:
        break;
    }
    state = ClockWork.idle;
    return result;
  }
}
