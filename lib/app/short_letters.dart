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

/// [text] with Latin letters inside Cyrillic words as Cyrillic again, for
/// a voice or a translator that goes by the letters.
String withFullLetters(String text) {
  if (!hasCyrillic(text)) return text;
  bool allTwins(String word) =>
      _latinLetter.allMatches(word).every((m) => _cyrillicOf[m[0]] != null);
  final parts = partsOf(text).toList();
  // Without a word that is truly Latin, one made of twins alone, such as
  // `c` or `HET`, belongs to the Cyrillic text as well.
  final onlyCyrillic = parts
      .where((p) => !p.kept)
      .expand((p) => _word.allMatches(p.text))
      .every((m) => allTwins(m[0]!));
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
