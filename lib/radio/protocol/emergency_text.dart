/// Emergency messages in the open format other apps send as plain text:
/// `MECP/<severity>/<codes> <free text>`. This app only reads them.
///
/// Anyone can send one, so nothing in it is proven, and what the codes stand
/// for isn't guessed at here.
library;

/// How serious an emergency message says it is.
enum EmergencySeverity { mayday, urgent, safety, routine }

/// An emergency message, as far as its text says.
final class EmergencyText {
  const EmergencyText({required this.severity, required this.codes});

  final EmergencySeverity severity;

  /// Its codes in capitals, a letter and two digits each.
  final List<String> codes;

  /// Whether it is an exercise: one of its codes is D00 to D09. Any other
  /// with a D, like D35, can be the name of a road or a place on a map.
  bool get isDrill => codes.any((c) => c.startsWith('D0'));

  /// Whether someone needs help now.
  bool get callsForHelp =>
      !isDrill &&
      (severity == EmergencySeverity.mayday ||
          severity == EmergencySeverity.urgent);

  /// Reads [body], or gives null when it isn't such a message. The format
  /// only counts at the very start, so talking about it is not a message,
  /// and it needs at least one code.
  static EmergencyText? parse(String body) {
    final start = _start.matchAsPrefix(body);
    if (start == null) return null;
    final codes = <String>[];
    var at = start.end;
    while (codes.length < _maxCodes) {
      final code = _code.matchAsPrefix(body, at);
      if (code == null) break;
      codes.add(code[1]!.toUpperCase());
      at = code.end;
    }
    if (codes.isEmpty) return null;
    return EmergencyText(
      severity: EmergencySeverity.values[int.parse(start[1]!)],
      codes: codes,
    );
  }

  /// Whether [body] starts like a mayday or an urgent message, a drill or
  /// not, whatever follows.
  static bool startsUrgent(String body) =>
      _urgentStart.matchAsPrefix(body) != null;

  /// Whether [body] starts like a mayday or an urgent message but has no
  /// code this app can read. Someone in trouble can mistype.
  static bool looksCutShort(String body) =>
      startsUrgent(body) && parse(body) == null;

  /// Whether [body] is an emergency message, mistyped or not.
  static bool isOne(String body) => parse(body) != null || startsUrgent(body);

  /// Whether [body] says that someone needs help now: a mayday or an urgent
  /// message that is no drill. A mistyped one counts too.
  static bool needsHelp(String body) =>
      parse(body)?.callsForHelp ?? startsUrgent(body);

  /// More than fit in one message.
  static const _maxCodes = 60;

  /// Spaces and marks that can't be seen may come first.
  static const _lead = r'[\s\u200B-\u200F\u2060\uFEFF]{0,16}';

  static final _start = RegExp(
    '${_lead}MECP {0,2}/ {0,2}([0-3]) {0,2}/ {0,4}',
    caseSensitive: false,
  );

  static final _urgentStart = RegExp(
    '${_lead}MECP {0,2}/ {0,2}[01](?![0-9])',
    caseSensitive: false,
  );

  /// One code, up to where the next would start. "D12th" is a word.
  static final _code = RegExp(
    r'([A-Za-z][0-9]{2})(?:(?=[A-Za-z][0-9]{2}(?![\p{L}\p{N}]))|'
    r'(?![\p{L}\p{N}])[\s,;/+.\-]{0,4})',
    unicode: true,
  );
}
