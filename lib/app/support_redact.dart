/// Taking what is private out of text before it goes in a support file.
///
/// It would rather hide too much than too little: a hidden signal reading
/// is a nuisance, a name or a place that gets out can't be taken back.
library;

/// What stands in for something hidden.
abstract final class Hidden {
  static const text = '[text hidden]';
  static const secret = '[password hidden]';
  static const key = '[key hidden]';
  static const place = '[place hidden]';
  static const address = '[address hidden]';
  static const phone = '[phone hidden]';
}

/// The most names looked for, so that the pattern stays a sensible size.
const maxHiddenNames = 5000;

/// Hides names, keys, places, addresses, passwords and quoted text. The
/// same name gets the same stand-in all through one file.
class SupportRedactor {
  SupportRedactor({
    Iterable<String> names = const [],
    Iterable<String> secrets = const [],
  }) {
    final kept = <String>{};
    for (final name in names) {
      final n = name.trim();
      // A single letter or digit says nothing, and would be all over.
      if (n.isEmpty || RegExp(r'^[\p{L}\p{N}\s]$', unicode: true).hasMatch(n)) {
        continue;
      }
      if (kept.length < maxHiddenNames) kept.add(n);
    }
    // The longest first, so "Ridge Relay" isn't taken for "Ridge".
    final ordered = kept.toList()..sort((a, b) => b.length.compareTo(a.length));
    for (final n in ordered) {
      _numbers.putIfAbsent(_fold(n), () => _numbers.length + 1);
    }
    _names = ordered.isEmpty ? null : _anywhere(ordered);
    final exact = {
      for (final s in secrets)
        if (s.trim().length >= 3) s.trim(),
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    _secrets = exact.isEmpty ? null : _anywhere(exact);
  }

  /// Finds each of [words], the longest first, from every place one can
  /// begin. A name that overlaps the one before it is found too.
  static RegExp _anywhere(List<String> words) => RegExp(
    '(?=(${words.map(_wholeWord).join('|')}))',
    caseSensitive: false,
    unicode: true,
  );

  final _numbers = <String, int>{};
  late final RegExp? _names;
  late final RegExp? _secrets;

  static String _fold(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static final _wordEdge = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);

  /// Scripts written without spaces: there, where a word ends can't be
  /// told, so a name is hidden wherever it stands.
  static final _unspaced = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]',
    unicode: true,
  );

  /// [name] as a pattern that isn't found inside a longer word.
  static String _wholeWord(String name) {
    bool edge(String c) => _wordEdge.hasMatch(c) && !_unspaced.hasMatch(c);
    final runes = name.runes.toList();
    final first = String.fromCharCode(runes.first);
    final last = String.fromCharCode(runes.last);
    final body = name.split(RegExp(r'\s+')).map(_escape).join(r'\s+');
    return '${edge(first) ? r'(?<![\p{L}\p{N}\p{M}])' : ''}'
        '$body'
        '${edge(last) ? r'(?![\p{L}\p{N}\p{M}])' : ''}';
  }

  /// [RegExp.escape], without the escapes a Unicode pattern refuses.
  static String _escape(String s) =>
      s.replaceAllMapped(RegExp(r'[\\^$.*+?()[\]{}|/]'), (m) => '\\${m[0]}');

  /// The stand-in for [name], such as "node-3".
  String nameFor(String name) {
    final n = _numbers.putIfAbsent(_fold(name), () => _numbers.length + 1);
    return 'node-$n';
  }

  // Log lines that end in what the person called a radio, or its address.
  // An old name isn't among the names known now, so these go by the line.
  static final _named = RegExp(
    r'(\b(?:connected to|(?:re)?connecting to|opening|connect tapped:'
    r'|saved data of|last radio) )(.+?)(?=: auto-connect is off|$)',
    multiLine: true,
  );

  static final _quoted = RegExp(
    r'"(?:\\.|[^"\\])*("|$)|'
    '\u201C[^\u201D]*(\u201D|\$)|\u2018[^\u2019]*(\u2019|\$)'
    r"|(?<![\p{L}\p{N}])'[^']*('(?![\p{L}\p{N}])|$)",
    unicode: true,
  );

  // Everything after the word goes, since a password can hold spaces.
  static final _password = RegExp(
    r'([\w.-]*(?:pass(?:words?|code|phrase|wd)|pwd|psk|secrets?|tokens?'
    r'|api[ _-]?keys?)|(?<![A-Za-z])(?:pass|pin|login))(?![A-Za-z])([\s:=]*)(.*)',
    caseSensitive: false,
  );

  /// The parts of a database or network error that repeat what was being
  /// saved or sent.
  static final _contents = RegExp(
    r'(\b(?:parameters|causing statement|body|content|payload)\b)'
    r'(\s*[:=]\s*)(.*)',
    caseSensitive: false,
  );

  /// The name of a Wi-Fi network, which can hold spaces.
  static final _wifi = RegExp(
    r'(\bssid\b|\bwi-?fi(?: network)?(?: name)?(?=\s*[:=]))([\s:=]*)(.*)',
    caseSensitive: false,
  );

  /// Where a file is, which on a computer has the person's name in it.
  /// Folders and files can have spaces in their names, so it goes on to the
  /// last slash, and then to the end of the file's name.
  static final _path = RegExp(
    r'(?<![\w.])(?:[A-Za-z]:[\\/]|~?/)(?=[^\s/\\])[^,;()"<>|*?:\r\n]*[\\/]'
    r'(?:[^\\/,;()"<>|*?:\r\n]*?\.[A-Za-z]\w*|\S*)',
  );

  static final _url = RegExp(
    r'\b[a-z][a-z0-9+.-]*://\S+',
    caseSensitive: false,
  );

  static final _email = RegExp(r'[^\s<>()]+@[^\s<>()]+\.[^\s<>()]+');

  /// Letters and digits in fours with colons between, also shortened, and
  /// Bluetooth addresses.
  static final _colons = RegExp(
    // A time of day looks much the same, and is left alone.
    r'(?<![\w:])(?!\d{1,2}:\d{2}:\d{2}(?![\w:]))(?:[0-9a-f]{0,4}:){2,7}[0-9a-f]{0,4}(?:%\w+)?(?![\w:])'
    r'|(?<!\w)(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?!\w)',
    caseSensitive: false,
  );

  static final _numbered = RegExp(
    r'(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?(?![\d.])',
  );

  /// "base.example.net", "radio.local", with or without a port.
  static final _host = RegExp(
    r'(?<![\p{L}\p{N}_-])(?:[\p{L}\p{N}_-]+\.)+\p{L}[\p{L}\p{N}-]+(?::\d+)?',
    unicode: true,
  );

  /// "radiobase:5000" and "localhost".
  static final _hostPort = RegExp(
    r'(?<![\w.-])[a-z][\w-]*:\d{2,5}(?!\w)|\blocalhost\b',
    caseSensitive: false,
  );

  /// "address = basecamp", as network errors put it.
  static final _hostField = RegExp(
    r'(\b(?:address|host|hostname|server|lookup)\b)(\s*[:=]\s*)([^\s,;)]+)',
    caseSensitive: false,
  );

  static final _hex = RegExp(
    // An ID in groups, then pairs with something between them, then one
    // long run.
    r'(?<![0-9a-z])[0-9a-f]{4,8}(?:-[0-9a-f]{4,12}){2,}'
    r'|(?<![0-9a-z])(?:0x)?[0-9a-f]{2}(?:[ :,-]+(?:0x)?[0-9a-f]{2}){3,}(?![0-9a-z])'
    r'|(?:0x)?[0-9a-f]{8,}|\d{7,}'
    // A short ID or the start of a key: with both letters and digits in it,
    // or too long to be a word.
    r'|(?<![0-9a-z])(?:0x)?(?=[a-f]*[0-9])(?=[0-9]*[a-f])[0-9a-f]{4,7}(?![0-9a-z])'
    r'|(?<![0-9a-z])[a-f]{6,7}(?![0-9a-z])',
    caseSensitive: false,
  );

  /// Phone numbers, with their country or in groups.
  static final _phone = RegExp(
    r'(?<![\w.])\+\d[\d ().-]{6,}\d'
    r'|(?<![\w.-])\(?\d{3}\)?[ .-]{1,2}\d{3}[ .-]\d{4}(?![\w.])'
    r'|(?<![\w.-])0\d{1,4}[ -]\d{3,4}[ -]\d{3,4}(?![\w.])',
  );

  /// A key or a code written in letters, digits and signs.
  static final _blob = RegExp(r'[A-Za-z0-9+/_=-]{24,}');

  static final _place = RegExp(
    // Degrees, minutes and seconds.
    r'[-+]?\d{1,3}(?:[.,]\d+)?\s*°[^,;)]*'
    // A labelled latitude or longitude, however rounded.
    r'|\b(?:lat|lon|lng|latitude|longitude)\b\W{0,4}[-+]?\d[\d.,]*'
    // Military and UTM grid references.
    r'|\b\d{1,2}\s?[C-HJ-NP-X]\s?[A-HJ-NP-Z]{2}\s?\d{1,5}\s?\d{1,5}\b'
    r'|\b\d{1,2}\s?[C-HJ-NP-X]\s+\d{5,7}\s+\d{6,8}\b'
    // Two decimal numbers together.
    r'|[-+]?\d{1,3}\.\d+\s*[NSEW]?\s*[,;/ ]\s*[-+]?\d{1,3}\.\d+\s*[NSEW]?\b'
    // The same with a comma for the decimals.
    r'|[-+]?(?<![\d,])\d{1,3},\d{2,}\s*[NSEW]?\s*(?:[;/ ]|,\s)\s*[-+]?\d{1,3},\d{2,}'
    // One number with enough decimals to be a place, unless it is the end
    // of a time, a version, or a reading with its unit.
    r'|[-+]?(?<![\d.]|\d:\d\d:|\bv|\bsnr[ :=]{1,2}-?)\d{1,3}\.\d{2,}(?!\.?\d)'
    r'(?!\s?(?:m?V|[kM]Hz|dBm?|m?s|%|[kMG]B)(?!\w))'
    r'|[-+]?(?<![\d,])\d{1,3},\d{4,}'
    // A locator square, such as FM05qe.
    r'|\b[A-R]{2}\d{2}[a-x]{2}(?:\d{2})?\b',
    caseSensitive: false,
  );

  /// "35 N", "80.5W". In small letters it would be taken for seconds.
  static final _heading = RegExp(r'[-+]?\d{1,3}(?:\.\d+)?\s?[NSEW]\b');

  /// [line] with everything private taken out.
  ///
  /// Everything is looked for in the line as it was written, and what is
  /// found is hidden in one go. Hiding one thing first could break up
  /// another, and leave the rest of a name or an address standing.
  String clean(String line) {
    final found = <_Private>[];
    void all(RegExp pattern, String label) {
      for (final m in pattern.allMatches(line)) {
        found.add((start: m.start, end: m.end, label: label));
      }
    }

    /// Only what comes after the word that gives it away.
    void after(RegExp pattern, String label) {
      for (final m in pattern.allMatches(line)) {
        final start = m.start + m[1]!.length + m[2]!.length;
        found.add((start: start, end: m.end, label: label));
      }
    }

    void words(RegExp? pattern, String Function(String word) label) {
      if (pattern == null) return;
      for (final m in pattern.allMatches(line)) {
        final word = m[1]!;
        found.add((
          start: m.start,
          end: m.start + word.length,
          label: label(word),
        ));
      }
    }

    words(_secrets, (_) => Hidden.address);
    words(_names, nameFor);
    for (final m in _named.allMatches(line)) {
      found.add((
        start: m.start + m[1]!.length,
        end: m.end,
        label: nameFor(m[2]!),
      ));
    }
    // An error's further lines show the text it stumbled over.
    final more = line.indexOf(RegExp(r'[\r\n]'));
    if (more >= 0) {
      found.add((start: more, end: line.length, label: ' ${Hidden.text}'));
    }
    all(_quoted, Hidden.text);
    after(_contents, Hidden.text);
    after(_password, Hidden.secret);
    after(_wifi, Hidden.address);
    after(_hostField, Hidden.address);
    for (final address in [_url, _path, _email, _numbered, _colons]) {
      all(address, Hidden.address);
    }
    all(_phone, Hidden.phone);
    all(_place, Hidden.place);
    all(_heading, Hidden.place);
    all(_hex, Hidden.key);
    all(_host, Hidden.address);
    all(_hostPort, Hidden.address);
    all(_blob, Hidden.key);

    found
      ..removeWhere((f) => f.end <= f.start)
      ..sort((a, b) => a.start.compareTo(b.start));
    final out = StringBuffer();
    var at = 0;
    for (var i = 0; i < found.length;) {
      // Whatever overlaps goes as one, called after its longest part.
      var longest = found[i];
      final start = longest.start;
      var end = longest.end;
      for (i++; i < found.length && found[i].start < end; i++) {
        final next = found[i];
        if (next.end > end) end = next.end;
        if (next.end - next.start > longest.end - longest.start) longest = next;
      }
      out
        ..write(line.substring(at, start))
        ..write(longest.label);
      at = end;
    }
    out.write(line.substring(at));
    return '$out';
  }
}

/// A stretch of text to hide, and what to put there.
typedef _Private = ({int start, int end, String label});
