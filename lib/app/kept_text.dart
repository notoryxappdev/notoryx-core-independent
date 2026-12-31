/// The parts of a message that must stay letter for letter, whatever else
/// is done to its words: names in mentions, links, channel names and
/// positions. Other phones find these by how they are written.
library;

final _kept = RegExp(
  [
    r'@\[[^\]]{1,32}\]',
    r'(?:https?|meshcore)://\S+',
    // A channel's name, where a word can start.
    r'(?<![^\s(,;:])#[^\s#.,;:!?)]+',
    r'(?:📍\s*)?(?<![\d.])-?\d{1,2}\.\d{3,},\s?-?\d{1,3}\.\d{3,}(?![\d.])',
  ].join('|'),
  caseSensitive: false,
  unicode: true,
);

/// [text] in order, cut into what is [kept] as it is and what isn't.
Iterable<({String text, bool kept})> partsOf(String text) sync* {
  var from = 0;
  for (final m in _kept.allMatches(text)) {
    if (m.start > from) {
      yield (text: text.substring(from, m.start), kept: false);
    }
    yield (text: m[0]!, kept: true);
    from = m.end;
  }
  if (from < text.length) yield (text: text.substring(from), kept: false);
}
