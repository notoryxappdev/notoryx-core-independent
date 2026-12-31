/// Command-line input that needs a second look before it runs.
library;

final _keyLosers = RegExp(
  r'^(erase|factory_reset|format|wipefs|set prv\.key)(\s|$)',
);
final _destructive = RegExp(r'^(reboot)(\s|$)');

/// Commands that are risky only with these exact words: one takes a
/// repeater off the mesh until it has new firmware, the other stops it
/// passing on every post that carries no region.
const _riskyWhole = ['start ota', 'region denyf *'];

bool _isRiskyWhole(String bare) =>
    _riskyWhole.contains(bare.split(RegExp(r'\s+')).join(' '));

/// [command] as the firmware reads it: without leading spaces or the
/// optional two-character `xx|` prefix that it echoes back.
String _bare(String command) {
  final text = command.trim();
  return (text.length > 4 && text[2] == '|' ? text.substring(3) : text)
      .trim()
      .toLowerCase();
}

/// Whether [command] erases or replaces the radio's private key.
bool commandLosesKey(String command) => _keyLosers.hasMatch(_bare(command));

/// Whether [command] should be confirmed before it runs.
bool isDestructiveCommand(String command) =>
    commandLosesKey(command) ||
    _destructive.hasMatch(_bare(command)) ||
    _isRiskyWhole(_bare(command));

/// The name of [command] for a confirmation, without its arguments, so a
/// private key being set isn't shown.
String riskyCommandName(String command) {
  final bare = _bare(command);
  if (_isRiskyWhole(bare)) return bare.split(RegExp(r'\s+')).join(' ');
  return bare.startsWith('set prv.key') ? 'set prv.key' : bare.split(' ').first;
}
