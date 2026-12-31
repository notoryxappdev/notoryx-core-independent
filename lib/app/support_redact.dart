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
    final ordered = kept.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final n in ordered) {
      _numbers.putIfAbsent(_fold(n), () => _numbers.length + 1);
    }
    _names = ordered.isEmpty
        ? null
        : RegExp(
            ordered.map(_wholeWord).join('|'),
            caseSensitive: false,
            unicode: true,
          );
    final exact = {
      for (final s in secrets)
        if (s.trim().length >= 3) s.trim(),
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    _secrets = exact.isEmpty
        ? null
        : RegExp(
            exact.map(_wholeWord).join('|'),
            caseSensitive: false,
            unicode: true,
          );
  }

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
  static String _escape(String s) => s.replaceAllMapped(
    RegExp(r'[\\^$.*+?()[\]{}|/]'),
    (m) => '\\${m[0]}',
  );

  /// The stand-in for [name], such as "node-3".
  String nameFor(String name) {
    final n = _numbers.putIfAbsent(
      _fold(name),
      () => _numbers.length + 1,
    );
    return 'node-$n';
  }

  // Log lines that end in what the person called a radio, or its address.
  // An old name isn't among the names known now, so these go by the line.
  static final _named = RegExp(
    r'(\b(?:connected to|(?:re)?connecting to|opening|connect tapped:'
    r'|saved data of|last radio) )(.+?)(?=: auto-connect is off|$)',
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
    r'|api[ _-]?keys?)|(?<![A-Za-z])(?:pass|pin|login))(?![A-Za-z]).*',
    caseSensitive: false,
  );

  /// The parts of a database or network error that repeat what was being
  /// saved or sent.
  static final _contents = RegExp(
    r'\b(parameters|causing statement|body|content|payload)\b\s*[:=].*',
    caseSensitive: false,
  );

  /// Where a file is, which on a computer has the person's name in it.
  static final _path = RegExp(
    r'(?<![\w.])(?:[A-Za-z]:[\\/]|~?/)(?:[^\s/\\]+[\\/])+\S*',
  );

  static final _url = RegExp(r'\b[a-z][a-z0-9+.-]*://\S+', caseSensitive: false);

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
    r'\b(address|host|hostname|server|lookup)(\s*[:=]\s*)[^\s,;)]+',
    caseSensitive: false,
  );

  static final _hex = RegExp(
    // Pairs with something between them, then one long run, then a short
    // run with both letters and digits in it.
    r'(?<![0-9a-z])(?:0x)?[0-9a-f]{2}(?:[ :,-]+(?:0x)?[0-9a-f]{2}){3,}(?![0-9a-z])'
    r'|(?:0x)?[0-9a-f]{8,}|\d{7,}'
    r'|(?<![0-9a-z])(?:0x)?(?=[a-f]*[0-9])(?=[0-9]*[a-f])[0-9a-f]{6,7}(?![0-9a-z])'
    r'|(?<![0-9a-z])[0-9a-f]{4,8}(?:-[0-9a-f]{4,12}){2,}',
    caseSensitive: false,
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
    // One number with enough decimals to be a place.
    r'|[-+]?(?<![\d.])\d{1,3}\.\d{2,}(?!\.?\d)'
    r'|[-+]?(?<![\d,])\d{1,3},\d{4,}'
    // A locator square, such as FM05qe.
    r'|\b[A-R]{2}\d{2}[a-x]{2}(?:\d{2})?\b',
    caseSensitive: false,
  );

  /// "35 N", "80.5W". In small letters it would be taken for seconds.
  static final _heading = RegExp(r'[-+]?\d{1,3}(?:\.\d+)?\s?[NSEW]\b');

  /// [line] with everything private taken out.
  String clean(String line) {
    // An error's further lines show the text it stumbled over.
    final lines = line.split(RegExp(r'[\r\n]+'));
    var s = lines.length > 1 ? '${lines.first} ${Hidden.text}' : line;
    s = s.replaceAllMapped(_named, (m) => '${m[1]}${nameFor(m[2]!)}');
    s = s.replaceAll(_quoted, Hidden.text);
    s = s.replaceAllMapped(_contents, (m) => '${m[1]}: ${Hidden.text}');
    s = s.replaceAllMapped(_password, (m) => '${m[1]} ${Hidden.secret}');
    s = s.replaceAll(_url, Hidden.address);
    s = s.replaceAll(_path, Hidden.address);
    s = s.replaceAll(_email, Hidden.address);
    if (_secrets case final secrets?) {
      s = s.replaceAll(secrets, Hidden.address);
    }
    // Names go before places and keys, which could take a part of one.
    if (_names case final names?) {
      s = s.replaceAllMapped(names, (m) => nameFor(m[0]!));
    }
    s = s.replaceAllMapped(_hostField, (m) => '${m[1]}${m[2]}${Hidden.address}');
    s = s.replaceAll(_numbered, Hidden.address);
    s = s.replaceAll(_colons, Hidden.address);
    s = s.replaceAll(_place, Hidden.place);
    s = s.replaceAll(_heading, Hidden.place);
    s = s.replaceAll(_hex, Hidden.key);
    s = s.replaceAll(_host, Hidden.address);
    s = s.replaceAll(_hostPort, Hidden.address);
    return s.replaceAll(_blob, Hidden.key);
  }
}
