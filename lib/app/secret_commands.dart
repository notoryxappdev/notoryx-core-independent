/// Commands that carry a password or a private key. They are sent like any
/// other, but what they carry is never kept or shown again.
library;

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
