/// "Are you OK?": one question sent to everyone on the trip, and a tally of
/// who answered what. One round at a time for each radio; it is stored, so
/// it is still there after the app was closed.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'automated_text.dart';
import 'calls_for_help.dart';
import 'collected.dart';
import 'connection.dart';
import 'language.dart';
import 'notifications.dart';
import 'radios.dart';
import 'reactions.dart';
import 'safety.dart';
import 'trip.dart';

/// The question, as it goes out. English on the air, so every app and every
/// person can read it.
const ruokQuestion = 'Are you OK? Reply OK or HELP.';

/// After this long without an answer someone counts as not answering.
const ruokNoAnswerAfter = Duration(minutes: 15);

/// A reply that comes later than this is no longer taken as an answer.
const ruokLateLimit = Duration(hours: 2);

/// Notification ids for "needs help" start here, one per person.
const ruokHelpBaseId = 0x7FFF0200;

/// What a reply to the question says.
enum RuokReply { ok, help, other }

const _okStarts = {'ok', 'okay', 'yes', 'fine', 'safe'};
const _helpWords = {'help', 'sos', 'no', 'injured', 'emergency'};
const _urgentWords = {'sos', 'injured', 'emergency'};
const _notWords = {'no', 'not', 'dont', "don't", 'without'};

/// Reads a reply to [ruokQuestion].
///
/// A reply that starts with ok, okay, yes, fine, safe or a thumbs up means
/// OK. One with the word help, sos, no, injured or emergency in it means
/// the person needs help. Anything else is an answer whose text has to be
/// read. Capitals don't matter and only whole words count, so "know" is
/// not "no".
///
/// A reply that starts like OK but then calls for help ("Yes, I need
/// help") counts as needing help: a false alarm costs less than a missed
/// one. "OK, no help needed" stays OK.
///
/// A reply made with a chat's reply button starts by naming who it answers,
/// `@[Name] OK`. That name is no part of the answer and is left out.
RuokReply classifyRuokReply(String text) {
  final said = parseReply(text.trim())?.text ?? text;
  if (isCallForHelp(said)) return RuokReply.help;
  final lower = said.trim().toLowerCase();
  final words = [for (final m in RegExp(r"[a-z']+").allMatches(lower)) m[0]!];
  bool callsForHelp() {
    for (var i = 0; i < words.length; i++) {
      if (_urgentWords.contains(words[i])) return true;
      if (words[i] == 'help' && (i == 0 || !_notWords.contains(words[i - 1]))) {
        return true;
      }
    }
    return false;
  }

  // The first word decides, whatever comes before it.
  final startsOk =
      lower.startsWith('👍') ||
      (words.isNotEmpty && _okStarts.contains(words.first));
  if (startsOk) return callsForHelp() ? RuokReply.help : RuokReply.ok;
  if (words.any(_helpWords.contains)) return RuokReply.help;
  return RuokReply.other;
}

/// Where one person stands in a round.
enum RuokState {
  /// Asked, and not long ago.
  waiting,
  ok,
  help,

  /// Answered with something that is neither; the text is shown.
  answered,
  noAnswer,

  /// The radio refused the question.
  notSent,
}

/// One person in a round.
final class RuokPerson {
  const RuokPerson({
    required this.key,
    required this.askedAt,
    this.sent = true,
    this.reply,
    this.text,
    this.answeredAt,
  });

  /// Their public key, in hex.
  final String key;

  /// When they were last asked.
  final DateTime askedAt;

  /// Whether the radio took the question.
  final bool sent;

  /// What their answer says; null until they answer.
  final RuokReply? reply;

  /// Their answer, as written.
  final String? text;
  final DateTime? answeredAt;

  RuokState stateAt(DateTime now) => switch (reply) {
    RuokReply.ok => RuokState.ok,
    RuokReply.help => RuokState.help,
    RuokReply.other => RuokState.answered,
    null when !sent => RuokState.notSent,
    null when now.difference(askedAt) >= ruokNoAnswerAfter =>
      RuokState.noAnswer,
    null => RuokState.waiting,
  };

  /// Whether something they wrote at [at] is this person's answer: the first
  /// thing they wrote after being asked, and within [ruokLateLimit].
  bool answeredBy(DateTime at) => reply == null && _inTime(at);

  /// Whether [at] is after the question and within [ruokLateLimit] of it.
  bool _inTime(DateTime at) =>
      sent && !at.isBefore(askedAt) && at.difference(askedAt) <= ruokLateLimit;

  /// Whether [text], written at [at], changes where this person stands:
  /// their first answer, or a later call for help from someone who had said
  /// something else. Once they need help nothing takes that back.
  bool changedBy(String text, DateTime at) {
    if (!_inTime(at) || parseReaction(text) != null) return false;
    // A machine answered, not a person.
    if (isAutomated(text)) return false;
    return reply == null ||
        (reply != RuokReply.help && classifyRuokReply(text) == RuokReply.help);
  }

  Map<String, Object?> _stored() => {
    'key': key,
    'asked': askedAt.millisecondsSinceEpoch,
    'sent': sent,
    'reply': ?reply?.name,
    'text': ?text,
    'answered': ?answeredAt?.millisecondsSinceEpoch,
  };

  static RuokPerson? _read(Object? stored) {
    if (stored case {'key': final String key, 'asked': final int asked}) {
      final answered = stored['answered'];
      return RuokPerson(
        key: key,
        askedAt: DateTime.fromMillisecondsSinceEpoch(asked),
        sent: stored['sent'] != false,
        reply: RuokReply.values
            .where((r) => r.name == stored['reply'])
            .firstOrNull,
        text: stored['text'] is String ? stored['text']! as String : null,
        answeredAt: answered is int
            ? DateTime.fromMillisecondsSinceEpoch(answered)
            : null,
      );
    }
    return null;
  }
}

/// One round of the question: when it was first asked and where everyone
/// stands.
final class RuokRound {
  const RuokRound({required this.startedAt, required this.people});

  final DateTime startedAt;
  final List<RuokPerson> people;

  /// How many people are in each state at [now].
  Map<RuokState, int> tally(DateTime now) {
    final counts = <RuokState, int>{};
    for (final p in people) {
      counts.update(p.stateAt(now), (n) => n + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  /// Who "Ask again" writes to at [now]: everyone still waiting, not
  /// answering, or never reached.
  List<String> toAskAgain(DateTime now) => [
    for (final p in people)
      if (const {
        RuokState.waiting,
        RuokState.noAnswer,
        RuokState.notSent,
      }.contains(p.stateAt(now)))
        p.key,
  ];

  /// The round after [key] wrote [text] at [at], or null when that changes
  /// nothing: they weren't asked, it came too early or too late, it is a
  /// reaction to a message and not a message, their phone sent it by itself,
  /// or they answered before and
  /// this isn't a call for help.
  RuokRound? withAnswer(String key, String text, DateTime at) {
    if (!people.any((p) => p.key == key && p.changedBy(text, at))) return null;
    return RuokRound(
      startedAt: startedAt,
      people: [
        for (final p in people)
          p.key == key
              ? RuokPerson(
                  key: key,
                  askedAt: p.askedAt,
                  reply: classifyRuokReply(text),
                  text: text,
                  answeredAt: at,
                )
              : p,
      ],
    );
  }

  String encode() => jsonEncode({
    'started': startedAt.millisecondsSinceEpoch,
    'people': [for (final p in people) p._stored()],
  });

  /// Reads what [encode] wrote; null for nothing or anything unreadable.
  static RuokRound? decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json case {
        'started': final int started,
        'people': final List<Object?> people,
      }) {
        return RuokRound(
          startedAt: DateTime.fromMillisecondsSinceEpoch(started),
          people: [for (final p in people) ?RuokPerson._read(p)],
        );
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}

String _setting(String radioKey) => 'trip_ruok:$radioKey';

/// A radio's round, as it changes; null when nobody was asked.
final ruokRoundProvider = StreamProvider.family<RuokRound?, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_setting(radioKey))
      .map((settings) => RuokRound.decode(settings[''])),
);

final ruokControllerProvider = Provider.family<RuokController, String>(
  RuokController.new,
);

/// Asks the roster and keeps the round.
class RuokController {
  RuokController(this._ref, this._radioKey);

  final Ref _ref;
  final String _radioKey;

  MeshStore get _store => _ref.read(storeProvider);

  /// The time to the millisecond, which is how exactly it is stored.
  DateTime _now() => DateTime.fromMillisecondsSinceEpoch(
    _ref.read(safetyClockProvider)().millisecondsSinceEpoch,
  );

  /// Sends the question to every trip contact and starts a new round in
  /// place of the last. Returns how many the radio took it for. Throws a
  /// [SafetyException] with no radio or nobody to ask.
  Future<int> ask() async {
    final safety = await loadedSafety(_ref);
    final keys = safety.tripContacts;
    final radio = _radioFor(keys);
    final now = _now();
    // The round is there before the first question goes out, so an answer
    // that comes while the others are still being asked finds it.
    await _store.saveSetting(
      _setting(_radioKey),
      RuokRound(
        startedAt: now,
        people: [for (final key in keys) RuokPerson(key: key, askedAt: now)],
      ).encode(),
    );
    final sent = await _send(radio, keys);
    await _change(
      (p) => sent.contains(p.key) || p.reply != null || p.askedAt != now
          ? p
          : RuokPerson(key: p.key, askedAt: now, sent: false),
    );
    return sent.length;
  }

  /// Sends the question again, only to those who haven't answered and are
  /// still trip contacts. Returns how many the radio took it for.
  Future<int> askAgain() async {
    final round = RuokRound.decode(await _store.setting(_setting(_radioKey)));
    if (round == null) return ask();
    final roster = (await loadedSafety(_ref)).tripContacts;
    final now = _now();
    final again = [
      for (final key in round.toAskAgain(now))
        if (roster.contains(key)) key,
    ];
    // Someone taken off the trip since leaves the tally too.
    if (round.people.any((p) => !roster.contains(p.key))) {
      await _change((p) => roster.contains(p.key) ? p : null);
    }
    if (again.isEmpty) return 0;
    final radio = _radioFor(again);
    // As in [ask]: asked first on paper, so a quick answer counts.
    final before = {for (final p in round.people) p.key: p};
    await _change(
      (p) => again.contains(p.key) && p.reply == null
          ? RuokPerson(key: p.key, askedAt: now)
          : p,
    );
    final sent = await _send(radio, again);
    await _change(
      (p) =>
          again.contains(p.key) &&
              !sent.contains(p.key) &&
              p.reply == null &&
              p.askedAt == now
          // The radio refused it: they stand where they stood.
          ? before[p.key] ?? p
          : p,
    );
    return sent.length;
  }

  /// Changes each person of the stored round in one step; null drops them.
  Future<void> _change(RuokPerson? Function(RuokPerson person) change) =>
      _store.changeSetting(_setting(_radioKey), (raw) {
        final round = RuokRound.decode(raw);
        if (round == null) return raw;
        return RuokRound(
          startedAt: round.startedAt,
          people: [for (final p in round.people) ?change(p)],
        ).encode();
      });

  /// Takes the tally away.
  Future<void> clear() => _store.removeSetting(_setting(_radioKey));

  /// Notes that [key] wrote [text] at [at]. Returns where they stand now
  /// when that changed it: their first answer, or a later call for help.
  Future<RuokReply?> heard(String key, String text, DateTime at) async {
    RuokReply? reply;
    await _store.changeSetting(_setting(_radioKey), (raw) {
      final next = RuokRound.decode(raw)?.withAnswer(key, text, at);
      if (next == null) return raw;
      reply = next.people.firstWhere((p) => p.key == key).reply;
      return next.encode();
    });
    return reply;
  }

  /// The connected radio, to ask [keys] with. Throws a [SafetyException]
  /// with no radio or nobody to ask.
  Connected _radioFor(List<String> keys) {
    final l10n = _ref.read(appL10nProvider);
    if (keys.isEmpty) throw SafetyException(l10n.tripNobodyToAsk);
    final state = _ref.read(connectionProvider);
    if (state is! Connected) throw SafetyException(l10n.notConnectedToRadio);
    if (state.sync.session.away != null) {
      throw SafetyException(l10n.netNotSentAway);
    }
    return state;
  }

  /// Sends the question to [keys] and returns the ones the radio took.
  Future<Set<String>> _send(Connected state, List<String> keys) async {
    final sent = <String>{};
    for (final key in keys) {
      try {
        await state.sync.sendDirect(
          PublicKey.fromHex(key),
          ruokQuestion,
          // Everyone has to be able to read it, whatever app they use.
          compress: false,
          safety: true,
        );
        sent.add(key);
      } on Object catch (e) {
        _ref.read(connectionLogProvider).add('are you ok: $e');
      }
    }
    return sent;
  }
}

/// Takes the roster's replies into the round, and notifies when someone
/// says they need help.
final ruokWatcherProvider = Provider<void>((ref) {
  StreamSubscription<Message>? incoming;

  // An answer that a radio had kept counts from when it was written.
  Future<void> heard(Message m, {DateTime? at}) async {
    if (m.outgoing || m.kind != MessageKind.direct) return;
    if (m.textType == TextType.cliData.value) return;
    final key = m.thread.substring(2);
    try {
      final reply = await ref
          .read(ruokControllerProvider(m.radioKey))
          .heard(
            key,
            m.body,
            at ?? DateTime.fromMillisecondsSinceEpoch(m.storedAt),
          );
      if (reply != RuokReply.help) return;
      final store = ref.read(storeProvider);
      final chat = await chatLinkFor(store, m.radioKey, m.thread);
      final roster = ref.read(safetyProvider).value?.tripContacts ?? const [];
      final place = roster.indexOf(key);
      final l10n = ref.read(appL10nProvider);
      await ref
          .read(messageNotifierProvider)
          .show(
            id: ruokHelpBaseId + (place < 0 ? maxTripContacts : place),
            title: l10n.ruokNeedsHelpTitle(chat.title),
            body: l10n.ruokNeedsHelpBody(m.body),
            chat: chat,
            kind: AlertKind.safety,
            radioKey: m.radioKey,
          );
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('are you ok: $e');
    }
  }

  void listenTo(RadioConnectionState state) {
    unawaited(incoming?.cancel());
    incoming = state is Connected
        ? state.sync.incoming.listen((m) => unawaited(heard(m)))
        : null;
  }

  // Also on the radios beside the one in use: someone may need help.
  final elsewhere = ref
      .read(otherRadiosIncomingProvider)
      .listen((m) => unawaited(heard(m)));
  final collected = ref.read(collectedProvider).stream.listen((from) {
    for (final m in from.messages) {
      unawaited(heard(m, at: writtenAt(m)));
    }
  });

  ref.onDispose(() {
    unawaited(incoming?.cancel());
    unawaited(elsewhere.cancel());
    unawaited(collected.cancel());
  });
  listenTo(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => listenTo(next));
});
