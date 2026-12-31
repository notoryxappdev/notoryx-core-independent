/// The settings a repeater keeps, and how each is read, checked and set
/// over its command line. Everything here is plain logic with no radio.
library;

import 'dart:convert';

/// How a setting is edited and compared.
enum SettingKind {
  /// One line of text.
  text,

  /// A password: written but never read.
  secret,

  /// Frequency, bandwidth, spreading factor and coding rate together.
  radio,

  /// A whole number.
  whole,

  /// A number that may have decimals.
  decimal,

  /// On or off.
  toggle,

  /// One of a short list of values.
  choice,

  /// A few lines of text; line breaks travel as `|`.
  lines,
}

/// Bandwidths a repeater can be set to, in kHz.
const radioBandwidths = <double>[
  7.8,
  10.4,
  15.6,
  20.8,
  31.25,
  41.7,
  62.5,
  125,
  250,
  500,
];

/// One setting of a repeater.
enum RepeaterSetting {
  name('name', SettingKind.text),
  adminPassword('password', SettingKind.secret, command: 'password'),
  guestPassword('guest.password', SettingKind.secret),
  readOnlyPassword('ro.password', SettingKind.secret),
  radio('radio', SettingKind.radio, readBack: false),
  txPower('tx', SettingKind.whole, min: 1, max: 30),
  rxGain('radio.rxgain', SettingKind.toggle),
  latitude('lat', SettingKind.decimal, min: -90, max: 90),
  longitude('lon', SettingKind.decimal, min: -180, max: 180),
  repeat('repeat', SettingKind.toggle),
  allowReadOnly('allow.read.only', SettingKind.toggle),
  multiAcks('multi.acks', SettingKind.toggle, zeroOne: true),
  loopDetect(
    'loop.detect',
    SettingKind.choice,
    choices: ['off', 'minimal', 'moderate', 'strict'],
  ),
  dutyCycle('dutycycle', SettingKind.decimal, min: 1, max: 100),
  airtimeFactor('af', SettingKind.decimal, min: 0, advanced: true),
  advertInterval(
    'advert.interval',
    SettingKind.choice,
    min: 60,
    max: 240,
    step: 10,
    zeroIsOff: true,
    choices: [
      '0', '60', '70', '80', '90', '100', '110', '120', '130', '140', //
      '150', '160', '170', '180', '190', '200', '210', '220', '230', '240',
    ],
  ),
  floodAdvertInterval(
    'flood.advert.interval',
    SettingKind.whole,
    min: 3,
    max: 168,
    zeroIsOff: true,
  ),
  floodMax('flood.max', SettingKind.whole, min: 0, max: 64),
  ownerInfo('owner.info', SettingKind.lines, readBack: false),
  pathHashMode(
    'path.hash.mode',
    SettingKind.choice,
    min: 0,
    max: 2,
    choices: ['0', '1', '2'],
    advanced: true,
  ),
  txDelay('txdelay', SettingKind.decimal, min: 0, max: 2, advanced: true),
  directTxDelay(
    'direct.txdelay',
    SettingKind.decimal,
    min: 0,
    max: 2,
    advanced: true,
  ),
  rxDelay('rxdelay', SettingKind.decimal, min: 0, advanced: true),
  interferenceThreshold(
    'int.thresh',
    SettingKind.whole,
    min: 0,
    advanced: true,
  ),
  agcResetInterval(
    'agc.reset.interval',
    SettingKind.whole,
    min: 0,
    max: 240,
    step: 4,
    advanced: true,
  );

  const RepeaterSetting(
    this.key,
    this.kind, {
    this.command,
    this.min,
    this.max,
    this.step,
    this.zeroIsOff = false,
    this.zeroOne = false,
    this.choices = const [],
    this.advanced = false,
    this._readBack = true,
  });

  /// The setting's name on the repeater's command line.
  final String key;
  final SettingKind kind;

  /// The whole command word when it isn't `set <key>`.
  final String? command;

  /// The lowest and highest value allowed, where there is a limit.
  final num? min;
  final num? max;

  /// Values must be a multiple of this.
  final int? step;

  /// Whether 0, outside the range, turns the setting off.
  final bool zeroIsOff;

  /// Whether a switch travels as `1`/`0` instead of `on`/`off`.
  final bool zeroOne;

  /// The values a choice offers, as sent.
  final List<String> choices;

  /// Whether this belongs with the settings few people need.
  final bool advanced;
  final bool _readBack;

  /// Whether the repeater can be asked for the current value.
  bool get readable => kind != SettingKind.secret;

  /// Whether a saved value is read back to check it.
  bool get readBack => readable && _readBack;

  /// The command that asks for the value, or null for a password.
  String? get readCommand => readable ? 'get $key' : null;

  /// The command that sets [value], given the way the form holds it.
  String setCommand(String value) => '${command ?? 'set $key'} ${_wire(value)}';

  String _wire(String value) => switch (kind) {
    SettingKind.toggle =>
      zeroOne ? (value == 'on' ? '1' : '0') : (value == 'on' ? 'on' : 'off'),
    SettingKind.lines =>
      value.trim().split(RegExp(r'\r?\n')).map((l) => l.trim()).join('|'),
    SettingKind.radio => normalRadio(value) ?? value.trim(),
    SettingKind.whole || SettingKind.decimal => _number(value),
    SettingKind.choice => value.trim().toLowerCase(),
    SettingKind.text => value.trim(),
    SettingKind.secret => value,
  };

  /// The choices to offer when the repeater reported [read]: an unlisted
  /// value it already has is kept in the list.
  List<String> options(String? read) => [
    ...choices,
    if (read != null && !choices.any((c) => sameValue(c, read))) read,
  ];

  /// What is wrong with [value] as typed, or null when it can be saved.
  /// [read] is the value the repeater reported, if any.
  SettingProblem? validate(String value, {String? read}) {
    final text = value.trim();
    final problem = switch (kind) {
      SettingKind.text ||
      SettingKind.lines => text.isEmpty ? const SettingProblem.empty() : null,
      SettingKind.secret => value.isEmpty ? const SettingProblem.empty() : null,
      SettingKind.toggle =>
        text == 'on' || text == 'off' ? null : const SettingProblem.empty(),
      SettingKind.choice =>
        options(read).any((c) => sameValue(c, text))
            ? null
            : _numberProblem(text),
      SettingKind.whole || SettingKind.decimal => _numberProblem(text),
      SettingKind.radio => _radioProblem(text, read),
    };
    if (problem != null) return problem;
    // Two characters and a bar go in front of every command.
    if (utf8.encode(setCommand(value)).length + 3 > maxCommandBytes) {
      return const SettingProblem.tooLong();
    }
    return null;
  }

  SettingProblem? _numberProblem(String text) {
    if (text.isEmpty) return const SettingProblem.empty();
    final number = double.tryParse(text.replaceAll(',', '.'));
    if (number == null || !number.isFinite) {
      return const SettingProblem.notNumber();
    }
    final whole = kind != SettingKind.decimal;
    if (whole && number != number.roundToDouble()) {
      return const SettingProblem.notWhole();
    }
    if (zeroIsOff && number == 0) return null;
    final low = min, high = max;
    if ((low != null && number < low) || (high != null && number > high)) {
      return high == null
          ? SettingProblem.tooLow(low!)
          : SettingProblem.outOfRange(low ?? 0, high, orOff: zeroIsOff);
    }
    if (step case final step? when number % step != 0) {
      return SettingProblem.notMultiple(step);
    }
    return null;
  }

  SettingProblem? _radioProblem(String text, String? read) {
    final parts = text.split(',').map((p) => p.trim()).toList();
    if (parts.length != 4 || parts.any((p) => p.isEmpty)) {
      return const SettingProblem.radioIncomplete();
    }
    final numbers = [for (final p in parts) double.tryParse(p)];
    if (numbers.any((n) => n == null || !n.isFinite)) {
      return const SettingProblem.notNumber();
    }
    final [freq!, bw!, sf!, cr!] = numbers;
    if (freq < 300 || freq > 2500) {
      return const SettingProblem.outOfRange(300, 2500, part: RadioPart.freq);
    }
    final readBw = radioParts(read)?.bandwidth;
    if (!radioBandwidths.contains(bw) && bw != readBw) {
      return const SettingProblem.badBandwidth();
    }
    if (sf != sf.roundToDouble() || cr != cr.roundToDouble()) {
      return const SettingProblem.notWhole();
    }
    if (sf < 5 || sf > 12) {
      return const SettingProblem.outOfRange(5, 12, part: RadioPart.sf);
    }
    if (cr < 5 || cr > 8) {
      return const SettingProblem.outOfRange(5, 8, part: RadioPart.cr);
    }
    return null;
  }

  /// Reads the repeater's answer to [readCommand].
  GetReply parseGet(String reply) {
    final text = reply.trim();
    final m = RegExp(r'^-?>\s*(.*)$', dotAll: true).firstMatch(text);
    if (m == null) return GetFailed(text);
    final value = _shown(m[1]!.trim());
    return value == null ? GetFailed(text) : GotValue(value);
  }

  /// [raw] from the repeater in the form the screen holds, or null when it
  /// makes no sense for this setting.
  String? _shown(String raw) {
    switch (kind) {
      case SettingKind.text:
        return raw;
      case SettingKind.secret:
        return null;
      case SettingKind.lines:
        return raw.split('|').map((l) => l.trim()).join('\n');
      case SettingKind.radio:
        return normalRadio(raw);
      case SettingKind.toggle:
        final on = _truth(raw);
        return on == null ? null : (on ? 'on' : 'off');
      case SettingKind.whole || SettingKind.decimal:
        final m = RegExp(r'^-?\d+(\.\d+)?').firstMatch(raw);
        if (m == null) return null;
        final number = double.parse(m[0]!);
        if (kind == SettingKind.whole && number != number.roundToDouble()) {
          return null;
        }
        return trimNumber(number);
      case SettingKind.choice:
        final word = raw.toLowerCase();
        final number = double.tryParse(word);
        if (number != null) return trimNumber(number);
        return choices.contains(word) ? word : null;
    }
  }

  bool get _isPosition => this == latitude || this == longitude;

  /// Whether [read] back from the repeater confirms that [sent] was saved.
  /// Like [sameValue], except that a repeater may round a position a
  /// little: up to 0.00001 degrees, about a meter, is fine.
  bool confirms(String read, String sent) {
    if (_isPosition) {
      final x = double.tryParse(read), y = double.tryParse(sent);
      if (x != null && y != null) return (x - y).abs() <= 0.0000101;
    }
    return sameValue(read, sent);
  }

  /// Whether [a] and [b] mean the same value: numbers by value (positions
  /// to six decimals), switches by meaning (`on`, `1` and `true` are
  /// equal), text as written.
  bool sameValue(String a, String b) {
    switch (kind) {
      case SettingKind.toggle:
        final x = _truth(a), y = _truth(b);
        return x != null && x == y;
      case SettingKind.whole || SettingKind.decimal || SettingKind.choice:
        final x = double.tryParse(a.trim().replaceAll(',', '.'));
        final y = double.tryParse(b.trim().replaceAll(',', '.'));
        if (x != null && y != null) {
          return _isPosition
              ? (x * 1e6).round() == (y * 1e6).round()
              : (x - y).abs() <= 0.0001;
        }
        return a.trim().toLowerCase() == b.trim().toLowerCase();
      case SettingKind.radio:
        final x = normalRadio(a), y = normalRadio(b);
        return x != null && x == y;
      case SettingKind.lines:
        return _wire(a) == _wire(b);
      case SettingKind.text:
        return a.trim() == b.trim();
      case SettingKind.secret:
        return a == b;
    }
  }
}

/// The longest command a repeater can be sent, in UTF-8 bytes.
const maxCommandBytes = 159;

/// Which of the radio's numbers a problem is about.
enum RadioPart { freq, sf, cr }

/// Why a typed value can't be saved.
final class SettingProblem {
  const SettingProblem.empty() : this._(SettingProblemKind.empty);
  const SettingProblem.notNumber() : this._(SettingProblemKind.notNumber);
  const SettingProblem.notWhole() : this._(SettingProblemKind.notWhole);
  const SettingProblem.tooLong() : this._(SettingProblemKind.tooLong);
  const SettingProblem.badBandwidth() : this._(SettingProblemKind.badBandwidth);
  const SettingProblem.radioIncomplete()
    : this._(SettingProblemKind.radioIncomplete);
  const SettingProblem.tooLow(num min)
    : this._(SettingProblemKind.tooLow, min: min);
  const SettingProblem.notMultiple(int step)
    : this._(SettingProblemKind.notMultiple, step: step);
  const SettingProblem.outOfRange(
    num min,
    num max, {
    bool orOff = false,
    RadioPart? part,
  }) : this._(
         SettingProblemKind.outOfRange,
         min: min,
         max: max,
         orOff: orOff,
         part: part,
       );

  const SettingProblem._(
    this.kind, {
    this.min,
    this.max,
    this.step,
    this.orOff = false,
    this.part,
  });

  final SettingProblemKind kind;
  final num? min;
  final num? max;
  final int? step;

  /// Whether 0 is also allowed, meaning off.
  final bool orOff;

  /// For the radio: which number is out of range.
  final RadioPart? part;

  @override
  bool operator ==(Object other) =>
      other is SettingProblem &&
      other.kind == kind &&
      other.min == min &&
      other.max == max &&
      other.step == step &&
      other.orOff == orOff &&
      other.part == part;

  @override
  int get hashCode => Object.hash(kind, min, max, step, orOff, part);

  @override
  String toString() => 'SettingProblem(${kind.name}, $min, $max, $step)';
}

enum SettingProblemKind {
  empty,
  notNumber,
  notWhole,
  tooLong,
  tooLow,
  outOfRange,
  notMultiple,
  badBandwidth,
  radioIncomplete,
}

/// The repeater's answer to a `get`.
sealed class GetReply {
  const GetReply();
}

/// It reported a value, in the form the screen holds.
final class GotValue extends GetReply {
  const GotValue(this.value);

  final String value;
}

/// It said something else, such as that it doesn't know the setting.
final class GetFailed extends GetReply {
  const GetFailed(this.reply);

  final String reply;
}

/// How a `set` went, going by the repeater's answer.
enum SetResult { saved, savedRebootNeeded, refused }

/// Reads the repeater's answer to a command that changes something. It
/// worked when the answer starts with `OK`, in any case and possibly after
/// an opening bracket, or reports the new admin password. A good answer
/// that mentions a reboot means the change waits for one.
SetResult parseSetReply(String reply) {
  final text = reply.trim().toLowerCase();
  final ok =
      RegExp(r'^[\[(<{]?\s*ok(?![a-z0-9])').hasMatch(text) ||
      text.startsWith('password now:');
  if (!ok) return SetResult.refused;
  return text.contains('reboot')
      ? SetResult.savedRebootNeeded
      : SetResult.saved;
}

/// The radio's four numbers.
typedef RadioParts = ({
  double frequency,
  double bandwidth,
  int spreadingFactor,
  int codingRate,
});

/// Reads `freq,bw,sf,cr` (MHz, kHz), or null when [text] isn't that.
RadioParts? radioParts(String? text) {
  if (text == null) return null;
  final parts = text.split(',').map((p) => double.tryParse(p.trim())).toList();
  if (parts.length != 4 || parts.any((p) => p == null || !p.isFinite)) {
    return null;
  }
  final [freq!, bw!, sf!, cr!] = parts;
  if (sf != sf.roundToDouble() || cr != cr.roundToDouble()) return null;
  return (
    frequency: freq,
    bandwidth: bw,
    spreadingFactor: sf.toInt(),
    codingRate: cr.toInt(),
  );
}

/// [text] as `freq,bw,sf,cr` with each number written the short way, or
/// null when it isn't four numbers.
String? normalRadio(String text) {
  final parts = radioParts(text);
  if (parts == null) return null;
  return '${trimNumber(parts.frequency)},${trimNumber(parts.bandwidth)},'
      '${parts.spreadingFactor},${parts.codingRate}';
}

/// Whether [frequencyMhz] is in the 902 to 928 MHz band, where the
/// bandwidth has to match the mesh around the repeater.
bool inSharedBand(double frequencyMhz) =>
    frequencyMhz >= 902 && frequencyMhz <= 928;

/// [number] without a pointless `.0`.
String trimNumber(double number) => number == number.roundToDouble()
    ? number.toInt().toString()
    : number.toString();

String _number(String value) {
  final number = double.tryParse(value.trim().replaceAll(',', '.'));
  return number == null ? value.trim() : trimNumber(number);
}

bool? _truth(String text) => switch (text.trim().toLowerCase()) {
  'on' || '1' || 'true' || 'yes' || 'enabled' => true,
  'off' || '0' || 'false' || 'no' || 'disabled' => false,
  _ => null,
};
