/// Builds the forwarding rule that drops or slows packets by the width of
/// their path IDs. Only repeater firmware with forwarding rules knows it.
library;

/// The path ID width a rule applies to.
enum PathWidth {
  any('*'),
  one('1'),
  two('2'),
  three('3'),
  twoAndUp('2+');

  const PathWidth(this.code);

  /// How the rule writes it.
  final String code;
}

/// The kind of traffic a rule applies to.
enum PathTraffic {
  radioFloods(null),
  bridge('b'),
  crossover('c'),
  bridgeAndCrossover('bc');

  const PathTraffic(this.code);

  /// How the rule writes it; radio floods leave the part out.
  final String? code;
}

/// The fewest and most packets a minute a limit can allow.
const pathLimitMin = 1;
const pathLimitMax = 65534;

/// The limit suggested to start from.
const pathLimitSuggested = 10;

/// Reads a typed limit, or null when it isn't a whole number in range.
int? parsePathLimit(String text) {
  final n = int.tryParse(text.trim());
  return n == null || n < pathLimitMin || n > pathLimitMax ? null : n;
}

/// The command for a rule on [width] and [traffic]: drop everything, or
/// with [perMinute] let that many through each minute.
String pathFilterCommand({
  required PathWidth width,
  required PathTraffic traffic,
  int? perMinute,
}) => [
  'set fr any',
  'pb=${width.code}',
  if (traffic.code case final code?) 'm=$code',
  perMinute == null ? 'd' : 'q=$perMinute',
].join(' ');
