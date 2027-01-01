/// Comparing text the way a person reads it: capitals, accents, invisible
/// characters and letters borrowed from other alphabets don't make two
/// texts different.
library;

/// Plain letters, and the ones that look like them or are them with an
/// accent. Both cases are listed where they look like different letters.
const _looksLike = {
  'a': 'àáâãäåāăąǎȁȃạảаαΑА',
  'b': 'βвΒВḃ',
  'c': 'çćĉċčсϲСϹ',
  'd': 'ðďđԁḋ',
  'e': 'èéêëēĕėęěẹẻёеєεΕЕ',
  'f': 'ƒḟϝ',
  'g': 'ĝğġģǵ',
  'h': 'ĥħһΗНн',
  'i': 'ìíîïĩīĭįıỉịіїιΙІЇ',
  'j': 'ĵјЈ',
  'k': 'ķĸκкΚК',
  'l': 'ĺļľŀłӏ',
  'm': 'мΜМṁ',
  'n': 'ñńņňŉŋηΝ',
  'o': 'òóôõöøōŏőơǒọỏоοσΟО',
  'p': 'рρΡРṗ',
  'q': 'ԛ',
  'r': 'ŕŗřг',
  's': 'śŝşšșѕЅṡ',
  't': 'ţťŧțтτΤТṫ',
  'u': 'ùúûüũūŭůűųưǔụủυ',
  'v': 'νѵ',
  'w': 'ŵẁẃẅԝωШш',
  'x': 'хχΧХ',
  'y': 'ýÿŷỳỵỷўуγΥУ',
  'z': 'źżžζΖ',
  'ss': 'ß',
  'ae': 'æ',
  'oe': 'œ',
};

final Map<int, String> _plain = {
  for (final MapEntry(key: plain, value: others) in _looksLike.entries)
    for (final rune in others.runes) rune: plain,
};

/// The plain ASCII character a decorated one stands for, such as a
/// full-width, circled or "mathematical" letter, or null.
int? _undecorated(int rune) => switch (rune) {
  >= 0xFF01 && <= 0xFF5E => rune - 0xFEE0,
  >= 0x1D400 && <= 0x1D6A3 => switch ((rune - 0x1D400) % 52) {
    final n when n < 26 => 0x41 + n,
    final n => 0x61 + n - 26,
  },
  >= 0x1D7CE && <= 0x1D7FF => 0x30 + (rune - 0x1D7CE) % 10,
  >= 0x24B6 && <= 0x24CF => 0x41 + rune - 0x24B6,
  >= 0x24D0 && <= 0x24E9 => 0x61 + rune - 0x24D0,
  >= 0x1F130 && <= 0x1F149 => 0x41 + rune - 0x1F130,
  >= 0x1F150 && <= 0x1F169 => 0x41 + rune - 0x1F150,
  >= 0x1F170 && <= 0x1F189 => 0x41 + rune - 0x1F170,
  _ => null,
};

/// Characters that take up no room of their own: joiners, direction marks,
/// soft hyphens, and accents typed after their letter.
bool _invisible(int rune) =>
    rune == 0xAD ||
    rune == 0x61C ||
    rune == 0x180E ||
    rune == 0xFEFF ||
    (rune >= 0x300 && rune <= 0x36F) ||
    (rune >= 0x200B && rune <= 0x200F) ||
    (rune >= 0x202A && rune <= 0x202E) ||
    (rune >= 0x2060 && rune <= 0x2069) ||
    (rune >= 0xFE00 && rune <= 0xFE0F);

/// [text] in small plain letters, with single spaces.
String foldText(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    // Most text is plain letters, which need no looking up.
    if (rune < 0x80) {
      out.writeCharCode(rune >= 0x41 && rune <= 0x5A ? rune + 0x20 : rune);
      continue;
    }
    if (_invisible(rune)) continue;
    if (_plain[rune] case final plain?) {
      out.write(plain);
      continue;
    }
    final lower = String.fromCharCode(_undecorated(rune) ?? rune).toLowerCase();
    for (final part in lower.runes) {
      if (!_invisible(part)) {
        out.write(_plain[part] ?? String.fromCharCode(part));
      }
    }
  }
  return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Whether [text] has [words] in it, compared as [foldText] does. Always
/// true without any words.
bool hasWords(String text, String words) {
  final wanted = foldText(words);
  // Nothing but characters that can't be seen: those have to be there.
  if (wanted.isEmpty) return text.contains(words.trim());
  return foldText(text).contains(wanted);
}

final _wordRun = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// The words in [text], folded, without punctuation or emoji.
List<String> foldedWords(String text) => [
  for (final m in _wordRun.allMatches(foldText(text))) m.group(0)!,
];
