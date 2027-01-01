/// What counts as a call for help. Everything that hides, quietens, alerts
/// about or answers messages asks here, so that they all agree.
library;

import '../radio/protocol/emergency_text.dart';
import '../radio/protocol/open_check_in.dart';
import 'bots.dart' show isSafetyTraffic;
import 'reactions.dart' show parseReply;
import 'text_folding.dart';

/// SOS as a word of its own, also with dots or spaces between the letters or
/// said several times in a row.
final _sos = RegExp(
  r'(?<![a-z])(?:s+[^\p{L}\p{N}]{0,3}o+[^\p{L}\p{N}]{0,3})+s+(?![a-z])',
  unicode: true,
);

/// The Cyrillic letter SOS starts and ends with there. It looks like a C.
final _cyrillicS = RegExp('[сС]');

/// Whether [body] could be a call for help, which no filter may hide: an
/// SOS however it's written, or word that someone missed their check-in.
bool mentionsSos(String body) =>
    body.contains('🆘') ||
    body.startsWith('Missed check-in') ||
    _sos.hasMatch(foldText(body.replaceAll(_cyrillicS, 's')));

/// Whether [body] raises the same alarm as an SOS: one that [mentionsSos],
/// or an emergency message of the two most serious kinds, mistyped or not.
/// A message that says it is a drill never does.
bool raisesSosAlarm(String body) {
  if (EmergencyText.parse(body)?.isDrill ?? false) return false;
  return EmergencyText.needsHelp(body) || mentionsSos(body);
}

/// Whether [body] is a call for help in any form this app knows: one that
/// [raisesSosAlarm], or a check-in from another app that says its sender
/// needs help.
bool isCallForHelp(String body) =>
    raisesSosAlarm(body) || openCheckInNeedsHelp(body);

/// Words that people in trouble use. They raise no alarm, because they are
/// also used in ordinary talk.
final _plainWords = RegExp(
  r'(?<![\p{L}\p{N}])(?:(?:mayday)+|emergency)(?![\p{L}\p{N}])',
  unicode: true,
);

/// Whether [body] is safety traffic that no filter may hide: a call for
/// help, this app's own check-ins, and whatever may be one of those. That
/// includes a drill of the two most serious kinds, in case it isn't one.
bool neverHidden(String body) =>
    isCallForHelp(body) ||
    mentionsSos(body) ||
    body.startsWith('Check-in:') ||
    EmergencyText.startsUrgent(body) ||
    _plainWords.hasMatch(foldText(body));

/// The words that say someone needs help when they answer whether they are
/// OK.
const helpWords = {'help', 'sos', 'no', 'injured', 'emergency'};

/// One of [words] and nothing else, said once or several times.
RegExp _only(Iterable<String> words) => RegExp(
  '^[^\\p{L}\\p{N}]*(${words.join('|')})'
  r'(?:[^\p{L}\p{N}]+\1)*[^\p{L}\p{N}]*$',
  unicode: true,
);

/// The [helpWords] but "no", which answers a great many other questions.
final _bareHelp = _only(helpWords.where((word) => word != 'no'));
final _bareNo = _only(['no']);

final _asksIfOk = RegExp(
  r'(?<![\p{L}\p{N}])are you ok(?:ay)?\s*(?:[^\p{L}\p{N}\s]|$)',
  unicode: true,
);

/// Whether [body] is a bare "no", also as a reply that names who it answers.
bool isBareNo(String body) => _isOnly(_bareNo, body);

/// Whether [body] asks if someone is OK.
bool asksIfOk(String body) => _asksIfOk.hasMatch(foldText(body));

bool _isOnly(RegExp words, String body) =>
    words.hasMatch(foldText(parseReply(body.trim())?.text ?? body));

/// Whether [body] belongs to anyone's safety: a call for help, a check-in,
/// a question whether someone is OK, or the bare answer that they aren't.
/// Such a text goes out exactly as it was written, because other phones read
/// it by its words, and it floods when its first try fails. It raises no
/// alarm by this alone.
///
/// A bare "no" isn't one by its word: it depends on what was asked, see
/// [isBareNo] and [asksIfOk].
bool isSafetyText(String body) =>
    neverHidden(body) || isSafetyTraffic(body) || _isOnly(_bareHelp, body);
