/// Asks a repeater one command at a time and matches each answer to its
/// question. Every command goes out with a two character tag and a bar in
/// front (`4F|get name`); the repeater puts the same tag in front of its
/// answer, so a late answer to an earlier question can't be mistaken for
/// the answer to this one.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/airtime.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'repeater_logins.dart' show LoginDoubtNotifier, loginDoubtProvider;
import 'repeater_settings.dart' show maxCommandBytes;

/// What came of asking a repeater something.
sealed class CommandReply {
  const CommandReply();
}

/// The repeater answered with [text], tag already taken off.
final class CommandAnswered extends CommandReply {
  const CommandAnswered(this.text);

  final String text;
}

/// Nothing came back in time. The answer may still turn up late.
final class CommandNoReply extends CommandReply {
  const CommandNoReply();
}

/// The radio could not send the command at all.
final class CommandNotSent extends CommandReply {
  const CommandNotSent();
}

/// An answer that arrived after its question was given up on.
typedef LateAnswer = ({String command, String text});

/// Splits the tag off a reply: `4F|OK` gives (`4F`, `OK`). Replies from
/// firmware that doesn't echo tags come back with a null tag.
({String? tag, String text}) splitTag(String reply) {
  final m = RegExp(r'^([0-9A-F]{2})\|(.*)$', dotAll: true).firstMatch(reply);
  return m == null ? (tag: null, text: reply) : (tag: m[1], text: m[2]!);
}

/// [number] as a tag: two uppercase hex digits.
String commandTag(int number) =>
    (number & 0xFF).toRadixString(16).toUpperCase().padLeft(2, '0');

/// [command] as somebody typed it, with a tag in front so its answer can't
/// be taken for the answer to something else the app is asking. Left alone
/// when it has a tag already or there is no room for one.
String tagTyped(String command, {math.Random? random}) {
  if (RegExp(r'^..\|').hasMatch(command) ||
      utf8.encode(command).length + 3 > maxCommandBytes) {
    return command;
  }
  final tag = commandTag((random ?? math.Random()).nextInt(256));
  return '$tag|$command';
}

/// Sends a command the person typed or tapped, whose answer is only shown
/// in the console. [doubt] is told which answer to look out for.
Future<void> sendTypedCommand(
  MeshSync sync,
  LoginDoubtNotifier doubt,
  PublicKey server,
  String command,
) async {
  final tagged = tagTyped(command);
  if (splitTag(tagged).tag case final tag?) doubt.typed(tag);
  await sync.sendCommand(server, tagged);
}

/// How long to wait for an answer: time on air for the question and the
/// answer over every hop, with room for each repeater's own delays. Never
/// under 12 s on a known route or 20 s when flooding, never over 45 s.
Duration replyWait({
  required Duration airtime,
  required int hops,
  required bool flood,
}) {
  // A flood has no known length; plan for a long way round.
  final legs = (flood ? math.max(hops, 8) : hops) + 1;
  final estimate = airtime * (legs * 2 * 2) + const Duration(seconds: 4);
  final floor = Duration(seconds: flood ? 20 : 12);
  if (estimate < floor) return floor;
  return estimate > maxReplyWait ? maxReplyWait : estimate;
}

/// The longest any command is waited for.
const maxReplyWait = Duration(seconds: 45);

/// How long after giving up an answer is still recognised.
const lateReplyWindow = Duration(minutes: 2);

class _Waiting {
  _Waiting(this.command, this.asked);

  final String command;
  final DateTime asked;

  /// One tag per attempt; an answer to any of them counts.
  final tags = <String>{};
  final answer = Completer<String>();
  DateTime? gaveUp;
}

/// The command line of one repeater.
final class RepeaterCommandLine {
  RepeaterCommandLine({
    required this._send,
    required Stream<String> replies,
    required this._wait,
    this._clock = DateTime.now,
    int? firstTag,
    this._ready,
    this.lateWindow = lateReplyWindow,
    this._onOutcome,
  }) : _nextTag = firstTag ?? math.Random().nextInt(256) {
    _sub = replies.listen(_onReply);
  }

  final Future<void> Function(String tagged) _send;
  final DateTime Function() _clock;

  /// How long each attempt waits for its answer, asked at each send.
  final Duration Function() _wait;

  /// Done once answers are being listened for; nothing is sent before.
  final Future<void>? _ready;

  /// How long after giving up an answer is still passed on as late.
  final Duration lateWindow;

  /// Hears how each question that went out ended.
  final void Function(CommandReply outcome)? _onOutcome;
  final _closed = Completer<void>();
  int _nextTag;
  late final StreamSubscription<String> _sub;
  final _waiting = <_Waiting>[];
  final _late = StreamController<LateAnswer>.broadcast();

  /// Answers that came after their question was given up on.
  Stream<LateAnswer> get late => _late.stream;

  /// Sends [command] and waits for the repeater's answer. Each of
  /// [attempts] goes out under a new tag, and an answer to any of them
  /// counts.
  Future<CommandReply> ask(String command, {int attempts = 1}) async {
    final reply = await _ask(command, attempts);
    if (reply is! CommandNotSent) _onOutcome?.call(reply);
    return reply;
  }

  /// Waits until answers are being listened for. False once disposed.
  Future<bool> _listening() async {
    if (_ready case final ready?) await Future.any([ready, _closed.future]);
    return !_closed.isCompleted;
  }

  Future<CommandReply> _ask(String command, int attempts) async {
    if (!await _listening()) return const CommandNotSent();
    _forgetOld();
    final entry = _Waiting(command, _clock());
    _waiting.add(entry);
    for (var attempt = 0; attempt < attempts; attempt++) {
      final tag = commandTag(_nextTag++);
      entry.tags.add(tag);
      try {
        await _send('$tag|$command');
      } on Object {
        // Refused, too long, or the radio went away: if no attempt got
        // out there is nothing to wait for.
        if (attempt == 0) {
          _waiting.remove(entry);
          return const CommandNotSent();
        }
      }
      try {
        final text = await entry.answer.future.timeout(_wait());
        _waiting.remove(entry);
        return CommandAnswered(text);
      } on TimeoutException {
        // Ask again, or give up below.
      }
    }
    entry.gaveUp = _clock();
    return const CommandNoReply();
  }

  /// Sends [command] without waiting for an answer, as for a reboot, which
  /// can't answer. False when the radio could not send it.
  Future<bool> sendOnly(String command) async {
    if (!await _listening()) return false;
    try {
      await _send('${commandTag(_nextTag++)}|$command');
      return true;
    } on Object {
      return false;
    }
  }

  void _onReply(String reply) {
    _forgetOld();
    final (:tag, :text) = splitTag(reply);
    final _Waiting? entry;
    if (tag != null) {
      // An answer to a question nobody here asked is somebody else's.
      entry = _waiting.where((w) => w.tags.contains(tag)).firstOrNull;
    } else {
      // Firmware that doesn't echo tags answers in the order it was asked.
      // A question already given up on no longer counts: its answer was
      // most likely lost, and this one belongs to a newer question.
      entry = _waiting.where((w) => w.gaveUp == null).firstOrNull;
    }
    if (entry == null) return;
    _waiting.remove(entry);
    if (entry.gaveUp == null) {
      entry.answer.complete(text);
    } else {
      _late.add((command: entry.command, text: text));
    }
  }

  void _forgetOld() {
    final now = _clock();
    _waiting.removeWhere(
      (w) => w.gaveUp != null && now.difference(w.gaveUp!) > lateWindow,
    );
  }

  /// Stops listening. Questions still waiting get no answer.
  void dispose() {
    if (!_closed.isCompleted) _closed.complete();
    _sub.cancel();
    _late.close();
  }
}

/// New console lines from one server, as they arrive: only what it says
/// after listening starts.
Stream<String> newConsoleReplies(
  MeshStore store,
  String radioKey,
  String serverHex, {
  void Function()? onListening,
}) async* {
  int? seen;
  await for (final lines in store.watchThread(
    radioKey,
    Threads.direct(serverHex),
    console: true,
    newest: 30,
  )) {
    final last = seen;
    seen = lines.isEmpty ? 0 : lines.last.id;
    if (last == null) {
      onListening?.call();
      continue;
    }
    for (final m in lines) {
      if (m.id > last && !m.outgoing) yield m.body;
    }
  }
}

/// Overrides how long a command waits for its answer. Null works it out
/// from the radio's settings and the route. Tests shorten it.
final repeaterReplyWaitProvider = Provider<Duration?>((ref) => null);

/// The command line of the repeater with this public key (hex), or null
/// with no radio connected.
final repeaterCommandLineProvider = Provider.autoDispose
    .family<RepeaterCommandLine?, String>((ref, serverHex) {
      final connection = ref.watch(connectionProvider);
      if (connection is! Connected) return null;
      final store = ref.watch(storeProvider);
      final server = PublicKey.fromHex(serverHex);
      final radio = connection.radio;
      var wait = ref.watch(repeaterReplyWaitProvider);
      final listening = Completer<void>();
      final ready = () async {
        if (wait == null) {
          // The route decides the wait; look it up before the first send.
          final contact = await store.contact(radio.key, serverHex);
          final length = contact?.outPathLength ?? pathUnknown;
          final flood = length == pathUnknown;
          wait = replyWait(
            airtime: loraAirtime(directPacketBytes(64), radio.self),
            hops: flood ? 0 : length & 0x3F,
            flood: flood,
          );
        }
        await listening.future;
      }();
      final line = RepeaterCommandLine(
        send: (tagged) => connection.sync.sendCommand(server, tagged),
        replies: newConsoleReplies(
          store,
          radio.key,
          serverHex,
          onListening: listening.complete,
        ),
        wait: () => wait ?? maxReplyWait,
        ready: ready,
        onOutcome: (outcome) {
          if (!ref.mounted) return;
          ref.read(loginDoubtProvider(serverHex).notifier).asked(
            switch (outcome) {
              CommandAnswered(:final text) => text,
              _ => null,
            },
          );
        },
      );
      ref.onDispose(line.dispose);
      return line;
    });
