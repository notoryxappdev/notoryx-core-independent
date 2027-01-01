/// Sending Cyrillic letters as the Latin ones that look the same. A
/// Cyrillic letter takes two bytes and a Latin one takes one, so more fits
/// in a message that reads just the same.
///
/// The swap is made once, before a message is stored and sent, so the chat,
/// every try and every reaction hold the same text.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/colour_photo.dart';
import 'calls_for_help.dart';
import 'chat_mark.dart';
import 'connection.dart';
import 'gifs.dart';
import 'kept_text.dart';
import 'reactions.dart';
import 'shared_items.dart';

const _prefix = 'short_letters.';

/// Only letters that can't be told apart. `Ё`, `З` and `Ь` have Latin
/// neighbours too, but those change how a word reads.
const _latin = {
  'А': 'A',
  'В': 'B',
  'Е': 'E',
  'К': 'K',
  'М': 'M',
  'Н': 'H',
  'О': 'O',
  'Р': 'P',
  'С': 'C',
  'Т': 'T',
  'Х': 'X',
  'а': 'a',
  'е': 'e',
  'о': 'o',
  'р': 'p',
  'с': 'c',
  'у': 'y',
  'х': 'x',
  // Ukrainian and Belarusian.
  'І': 'I',
  'і': 'i',
  // Serbian and Macedonian.
  'Ј': 'J',
  'ј': 'j',
  'Ѕ': 'S',
  'ѕ': 's',
};

final _cyrillicOf = {
  for (final MapEntry(key: c, value: l) in _latin.entries) l: c,
};

final _cyrillic = RegExp(r'\p{Script=Cyrillic}', unicode: true);
final _latinLetter = RegExp('[A-Za-z]');
final _word = RegExp(r'\p{L}+', unicode: true);

/// The name in front of a forwarded message.
final _forwarded = RegExp('^Fwd [^:]{1,32}: ');

bool hasCyrillic(String text) => _cyrillic.hasMatch(text);

/// [text] with the letters that have a Latin twin as that twin. Unchanged
/// when it is a call for help or anything else that others read by its
/// exact words. Names, links, channel names and positions stay as they are.
String withShortLetters(String text) {
  if (!hasCyrillic(text) ||
      isSafetyText(text) ||
      parseReaction(text) != null ||
      gifIdIn(text) != null ||
      anyPhotoIdIn(text) != null ||
      // The name of a place goes with its position.
      sharedPosition(text) != null ||
      text.trimLeft().startsWith('!')) {
    return text;
  }
  final name = _forwarded.firstMatch(text)?[0] ?? '';
  final out = StringBuffer(name);
  for (final part in partsOf(text.substring(name.length))) {
    out.write(part.kept ? part.text : part.text.split('').map(_short).join());
  }
  final short = out.toString();
  // It must not turn into something that means more than it did.
  return isSafetyText(short) ? text : short;
}

String _short(String letter) => _latin[letter] ?? letter;

/// A call for help by its letters, however often and with whatever between
/// them: `SOS`, `S O S`, `sossos`.
final _sos = RegExp(
  r'(?<!\p{L})s[s\s.,!_-]*(?:o[o\s.,!_-]*s[s\s.,!_-]*)+(?!\p{L})',
  unicode: true,
  caseSensitive: false,
);

/// Letters that only some languages in Cyrillic have, by their Latin twin.
/// Elsewhere those Latin letters are what they look like, as in `SIM`.
const _rare = {'s': 'ѕЅ', 'i': 'іІ', 'j': 'јЈ'};

/// Letters no text has without the [_rare] one being in its alphabet too.
const _alongside = {'i': 'їЇєЄґҐўЎ', 'j': 'ђЂћЋџЏљЉњЊѓЃќЌ'};

/// The [_rare] letters in the alphabet of [text], which has these [words].
Set<String> _rareIn(String text, Iterable<String> words) => {
  for (final MapEntry(key: small, value: own) in _rare.entries)
    if ('$own${_alongside[small] ?? ''}'.split('').any(text.contains) ||
        words.any((w) => hasCyrillic(w) && _spelledWith(w, small)))
      small,
};

/// Whether the half Cyrillic [word] has [small] as one of its own letters:
/// `Привiт`, `Iван` or `ПРИВIТ`, but not `ITшник`. There's no telling for a
/// capital S, as in `SMSка`.
bool _spelledWith(String word, String small) {
  if (word.contains(small)) return true;
  final capital = small.toUpperCase();
  if (small == 's' || !word.contains(capital)) return false;
  return word.toUpperCase() == word ||
      (word.startsWith(capital) &&
          word.substring(1) == word.substring(1).toLowerCase());
}

/// [text] with Latin letters inside Cyrillic words as Cyrillic again, for
/// a voice or a translator that goes by the letters.
String withFullLetters(String text) {
  if (!hasCyrillic(text)) return text;
  // What stays as it is, and what may be Cyrillic.
  final parts = <({String text, bool kept})>[];
  for (final part in partsOf(text)) {
    if (part.kept) {
      parts.add((text: part.text, kept: true));
      continue;
    }
    var from = 0;
    for (final m in _sos.allMatches(part.text)) {
      parts
        ..add((text: part.text.substring(from, m.start), kept: false))
        ..add((text: m[0]!, kept: true));
      from = m.end;
    }
    parts.add((text: part.text.substring(from), kept: false));
  }
  final words = [
    for (final part in parts)
      if (!part.kept)
        for (final m in _word.allMatches(part.text)) m[0]!,
  ];
  final rare = _rareIn(text, words);
  bool isTwin(String letter) {
    final small = letter.toLowerCase();
    return _cyrillicOf.containsKey(letter) &&
        (!_rare.containsKey(small) || rare.contains(small));
  }

  bool allTwins(String word) =>
      _latinLetter.allMatches(word).every((m) => isTwin(m[0]!));
  // Without a word that is truly Latin, one made of twins alone, such as
  // `c` or `HET`, belongs to the Cyrillic text as well.
  final onlyCyrillic = words.every(allTwins);
  return [
    for (final part in parts)
      if (part.kept)
        part.text
      else
        part.text.replaceAllMapped(_word, (m) {
          final word = m[0]!;
          return (onlyCyrillic || hasCyrillic(word)) && allTwins(word)
              ? word.split('').map((c) => _cyrillicOf[c] ?? c).join()
              : word;
        }),
  ].join();
}

/// The chats, by their mark, that send short letters.
final _shortChatsProvider = StreamProvider<Set<String>>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_prefix)
      .map((rows) => rows.keys.toSet()),
);

/// Whether the chat with this mark sends short letters.
final shortLettersProvider = Provider.family<bool, String?>(
  (ref, mark) => ref.watch(_shortChatsProvider).value?.contains(mark) ?? false,
);

Future<void> setShortLetters(
  MeshStore store,
  String mark, {
  required bool on,
}) => on
    ? store.saveSetting('$_prefix$mark', '1')
    : store.removeSetting('$_prefix$mark');

/// [text] as it goes out in [thread] of the radio [radioKey]: every way of
/// sending what a person wrote goes through here, before it is stored.
Future<String> asSentIn(
  MeshStore store,
  String radioKey,
  String thread,
  String text,
) async {
  if (!hasCyrillic(text)) return text;
  final mark = await chatMark(store, radioKey, thread);
  if (mark == null || await store.setting('$_prefix$mark') == null) {
    return text;
  }
  return withShortLetters(text);
}
