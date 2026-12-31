/// Reading and writing CSV that is safe to open in a spreadsheet.
library;

/// Characters that make a spreadsheet run a cell as a formula.
const _formulaStarts = {'=', '+', '-', '@', '\t', '\r'};

bool _startsFormula(String text) =>
    text.isNotEmpty && _formulaStarts.contains(text[0]);

/// [text] as one cell. Text a spreadsheet would run as a formula gets a
/// straight apostrophe in front, which it shows as plain text.
String csvCell(String text) {
  // An apostrophe already there is kept apart from the one added here.
  final first = text.replaceFirst(RegExp("^'+"), '');
  final safe =
      _startsFormula(text.trimLeft()) ||
          _startsFormula(text) ||
          (text.startsWith("'") && _startsFormula(first))
      ? "'$text"
      : text;
  return safe.contains(RegExp('[",;\r\n]')) || safe != safe.trim()
      ? '"${safe.replaceAll('"', '""')}"'
      : safe;
}

/// The text [csvCell] was given for a cell now holding [cell].
String csvOriginal(String cell) {
  if (!cell.startsWith("'")) return cell;
  final rest = cell.substring(1);
  final bare = rest.replaceFirst(RegExp("^'+"), '');
  return _startsFormula(rest.trimLeft()) ||
          _startsFormula(rest) ||
          _startsFormula(bare)
      ? rest
      : cell;
}

/// The rows of [text], split at [separator]. Cells in double quotes may
/// hold separators and line ends.
Iterable<List<String>> csvRows(String text, String separator) sync* {
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var i = 0;
  while (i < text.length) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == separator) {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      yield row;
      row = <String>[];
    } else {
      cell.write(c);
    }
    i++;
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    yield row;
  }
}
