/// Commands that carry a password or a private key. They are sent like any
/// other, but what they carry is never kept or shown again.
library;

import 'repeater_command_line.dart' show splitTag;

const _dots = '••••••';

/// The words that say a setting is a secret, wherever they are in its name:
/// `guest.password`, `wifi.pwd`, `prv.key`, `bridge.secret`.
final _secretName = RegExp(
  r'pass|pwd|prv|priv|secret|psk|token|(^|\.)key(\.|$)',
  caseSensitive: false,
);

/// A tag like `4F|` in front, then the command with its words.
final _parts = RegExp(r'^(\s*(?:..\|)?\s*)(.*)$', dotAll: true);

/// Where the secret in [text] begins, or null when it has none. [text] is
/// without its tag.
int? _secretAt(String text) {
  final words = RegExp(r'\S+').allMatches(text).toList();
  if (words.isEmpty) return null;
  final first = words.first[0]!.toLowerCase();
  // `password x`, and answers such as `password now: x`.
  if (_secretName.hasMatch(first)) {
    final now = words.length > 1 && words[1][0]!.toLowerCase() == 'now:';
    final at = now ? 2 : 1;
    return words.length > at ? words[at].start : null;
  }
  if (first == 'login' && words.length > 1) return words[1].start;
  if (first == 'set' &&
      words.length > 2 &&
      _secretName.hasMatch(words[1][0]!)) {
    return words[2].start;
  }
  return null;
}

/// Whether [command] carries a password or a private key.
bool hasSecret(String command) =>
    _secretAt(_parts.firstMatch(command)![2]!) != null;

/// [command], or what came back for it, with dots for a password or key.
String withoutSecret(String command) {
  final m = _parts.firstMatch(command)!;
  final at = _secretAt(m[2]!);
  return at == null ? command : '${m[1]}${m[2]!.substring(0, at)}$_dots';
}

/// Names with "key" in them that are no secret.
final _publicName = RegExp(r'(^|\.)pub', caseSensitive: false);

/// Whether [command] asks for a password or a private key, so that the
/// answer is the secret.
bool readsSecret(String command) {
  final words = _parts.firstMatch(command)![2]!.trim().split(RegExp(r'\s+'));
  return words.length > 1 &&
      words[0].toLowerCase() == 'get' &&
      _secretName.hasMatch(words[1]) &&
      !_publicName.hasMatch(words[1]);
}

/// [answer] with dots for all it says. Its tag stays.
String maskedAnswer(String answer) {
  final (:tag, :text) = splitTag(answer);
  return '${tag == null ? '' : '$tag|'}'
      '${text.startsWith('>') ? '> ' : ''}$_dots';
}

/// How long after a command its answer may still come. What is open longer
/// has been lost, and no longer counts.
const openCommandLimit = Duration(minutes: 30);

typedef _Open = ({String? tag, bool secret, int storedAt, int sentAt});

/// Follows one console, line by line from the oldest, and leaves passwords
/// and keys out of the answers.
///
/// An answer with a tag belongs to the last command with that tag. One
/// without may belong to any command still open, and nothing says to which.
/// So as long as one that reads a secret is open, every such answer is taken
/// for the secret, until as many came as commands were open up to it: dots
/// too many cost less than a password shown.
final class SecretAnswers {
  final _tags = <String, bool>{};

  /// What may still be answered, oldest first.
  final _open = <_Open>[];

  /// [command] went out. [storedAt] is when this phone kept it, in
  /// milliseconds, and [sentAt] the time it carries, in seconds. The two
  /// differ in lines that were brought in from elsewhere.
  void sent(String command, {required int storedAt, required int sentAt}) {
    final tag = splitTag(command).tag;
    final secret = readsSecret(command);
    if (tag != null) _tags[tag] = secret;
    _open
      ..removeWhere(
        (o) =>
            _lapsed(storedAt - o.storedAt) ||
            _lapsed((sentAt - o.sentAt) * 1000),
      )
      ..add((tag: tag, secret: secret, storedAt: storedAt, sentAt: sentAt));
  }

  /// [answer], kept at [storedAt], as it may be kept and shown.
  String received(String answer, {required int storedAt}) {
    _open.removeWhere((o) => _lapsed(storedAt - o.storedAt));
    final tag = splitTag(answer).tag;
    if (tag != null) {
      final at = _open.lastIndexWhere((o) => o.tag == tag);
      if (at >= 0) _open.removeAt(at);
      return _tags[tag] ?? false ? maskedAnswer(answer) : withoutSecret(answer);
    }
    final secret = _open.any((o) => o.secret);
    if (_open.isNotEmpty) _open.removeAt(0);
    return secret ? maskedAnswer(answer) : withoutSecret(answer);
  }

  static bool _lapsed(int milliseconds) =>
      milliseconds > openCommandLimit.inMilliseconds;
}
