/// What the bot answered lately, and what it held back and why.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';

const botLogSetting = 'bot_log';

/// How many entries are kept.
const maxBotLog = 30;

/// How an answer went.
enum BotOutcome {
  sent,

  /// The same was asked a moment ago.
  tooSoon,

  /// The most for this hour went out.
  limit,

  /// Only some people may ask, and this isn't one of them.
  notAllowed,
  sos,

  /// A scan or an update is using the radio.
  busy,

  /// The chat is limited to an area, which an answer can't keep to.
  area,

  /// The radio didn't take it, or there was no room for it.
  failed,
}

/// One answer, or one held back. [what] is the command or the rule's words.
typedef BotLogEntry = ({
  DateTime at,
  String who,
  String what,
  BotOutcome outcome,
});

List<BotLogEntry> decodeBotLog(String? raw) {
  if (raw == null) return const [];
  try {
    return [
      for (final e in jsonDecode(raw) as List)
        if (e case {
          'at': final int at,
          'who': final String who,
          'what': final String what,
          'how': final String how,
        })
          if (BotOutcome.values.asNameMap()[how] case final outcome?)
            (
              at: DateTime.fromMillisecondsSinceEpoch(at),
              who: who,
              what: what,
              outcome: outcome,
            ),
    ];
  } on Object {
    return const [];
  }
}

String _short(String text) {
  final runes = text.runes;
  return runes.length <= 40 ? text : String.fromCharCodes(runes.take(40));
}

/// Adds [entry] in front, dropping the oldest over [maxBotLog].
Future<void> addBotLog(MeshStore store, BotLogEntry entry) =>
    store.changeSetting(
      botLogSetting,
      (raw) => jsonEncode([
        for (final e in [entry, ...decodeBotLog(raw)].take(maxBotLog))
          {
            'at': e.at.millisecondsSinceEpoch,
            'who': _short(e.who),
            'what': _short(e.what),
            'how': e.outcome.name,
          },
      ]),
    );

/// The answers, the newest first.
final botLogProvider = StreamProvider<List<BotLogEntry>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(botLogSetting)
        .map((s) => decodeBotLog(s[''])),
  ),
);
