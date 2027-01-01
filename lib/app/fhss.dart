/// Frequency hopping (FHSS) plans for MeshCore radios whose firmware was
/// built with hopping support.
///
/// The radio does all the hopping. The app only builds the text commands
/// (`set fhss ...`, `get fhss`) that go through the companion command
/// line, and reads the replies. Pure Dart, no Flutter imports.
library;

import 'dart:math' as math;

/// How the radio joins or keeps the hop schedule.
enum FhssMode {
  off('off'),

  /// Listen first, then start a schedule if nobody else has one.
  auto('auto'),

  /// Never start a schedule; wait until one is heard.
  follow('follow'),

  /// Start a schedule straight away and keep the local timing.
  leader('leader');

  const FhssMode(this.keyword);

  /// The word the firmware uses for this mode.
  final String keyword;

  static FhssMode? fromKeyword(String word) {
    for (final m in values) {
      if (m.keyword == word) return m;
    }
    return null;
  }
}

/// Where the radio is in finding the hop schedule.
enum FhssLock {
  off('off'),
  search('search'),
  tentative('tentative'),
  locked('locked'),
  originating('originating'),
  leader('leader');

  const FhssLock(this.keyword);
  final String keyword;

  /// Whether the radio can send and receive on the schedule now.
  bool get onSchedule =>
      this == locked || this == originating || this == leader;

  static FhssLock? fromKeyword(String word) {
    for (final s in values) {
      if (s.keyword == word) return s;
    }
    return null;
  }
}

/// Why the firmware would refuse a plan.
enum FhssPlanError {
  channelCount,
  seed,
  range,
  bandwidth,
  channelsDoNotFit,
  spreadingFactor,
  codingRate,
  spacingSeedNeedsRoom,
}

/// A plan the radio accepts but that falls outside the US 902-928 MHz
/// hopping rules (FCC 15.247). Advisory only: the app can't judge
/// compliance, and the radio does not enforce these.
enum FhssAdvisory {
  /// Part of the range is outside 902-928 MHz.
  outsideUsBand,

  /// Fewer hopping channels than the rule asks for at this bandwidth.
  tooFewChannels,

  /// Hopping channels wider than 500 kHz aren't allowed.
  bandwidthTooWide,

  /// A full-size packet stays on one channel longer than 0.4 s.
  longPackets,

  /// A spacing seed can put neighbouring channels closer together than
  /// their real occupied width.
  tightSpacing,
}

/// One hopping plan: the channels, their order and the LoRa settings.
/// Every radio on the mesh needs the same plan.
class FhssPlan {
  const FhssPlan({
    this.count = 64,
    this.orderSeed = 1,
    this.spacingSeed = 0,
    this.lowKhz = 902000,
    this.highKhz = 928000,
    this.bwHz = 125000,
    this.sf = 7,
    this.cr = 5,
  });

  /// The plan `set fhss default` selects: 64 channels, 25.6 s cycle.
  static const firmwareDefault = FhssPlan();

  /// 50 channels across 902-928 MHz: 520 kHz apart, 20 s cycle.
  static const us50 = FhssPlan(count: 50);

  static const maxChannels = 128;
  static const slotMs = 400;
  static const preambleSymbols = 32;

  /// The largest frame a MeshCore radio sends, in bytes.
  static const maxFrameBytes = 255;
  static const _maxSeed = 0xFFFFFFFF;

  /// Number of hopping channels, 2-128.
  final int count;

  /// Picks the order the channels are visited in. 1 is the shared default.
  final int orderSeed;

  /// Moves each channel inside its share of the band. 0 is even spacing.
  final int spacingSeed;

  /// Band edges in kHz.
  final int lowKhz;
  final int highKhz;

  /// LoRa bandwidth in Hz.
  final int bwHz;

  /// LoRa spreading factor, 5-12.
  final int sf;

  /// LoRa coding rate denominator: 5 means 4/5.
  final int cr;

  FhssPlan copyWith({
    int? count,
    int? orderSeed,
    int? spacingSeed,
    int? lowKhz,
    int? highKhz,
    int? bwHz,
    int? sf,
    int? cr,
  }) => FhssPlan(
    count: count ?? this.count,
    orderSeed: orderSeed ?? this.orderSeed,
    spacingSeed: spacingSeed ?? this.spacingSeed,
    lowKhz: lowKhz ?? this.lowKhz,
    highKhz: highKhz ?? this.highKhz,
    bwHz: bwHz ?? this.bwHz,
    sf: sf ?? this.sf,
    cr: cr ?? this.cr,
  );

  /// Width of each channel's share of the band, in Hz. With even spacing
  /// this is also the distance between channel centres.
  int get spacingHz => count == 0 ? 0 : (highKhz - lowKhz) * 1000 ~/ count;

  /// Centre of the lowest channel, which is also where radios meet to
  /// exchange timing.
  int get firstCenterHz =>
      count == 0 ? 0 : lowKhz * 1000 + (highKhz - lowKhz) * 500 ~/ count;

  /// Time to visit every channel once.
  Duration get cycle => Duration(milliseconds: slotMs * count);

  /// Largest whole-kHz shift a spacing seed can apply, as the firmware
  /// works it out. Zero means there's no room for a spacing seed.
  int get maxOffsetKhz {
    final width = spacingHz;
    return width > bwHz + 1000 ? (width - bwHz - 1000) ~/ 2000 : 0;
  }

  /// Time on air of a [bytes]-long frame with this plan's settings and
  /// the 32-symbol hopping preamble, in milliseconds.
  double frameAirtimeMs(int bytes) {
    final symbolMs = (1 << sf) * 1000 / bwHz;
    final lowRate = symbolMs >= 16 ? 1 : 0;
    final bits = 8 * bytes - 4 * sf + 28 + 16;
    final perSymbol = 4 * (sf - 2 * lowRate);
    final payload = 8 + math.max((bits / perSymbol).ceil() * cr, 0);
    return (preambleSymbols + 4.25 + payload) * symbolMs;
  }

  /// The longest frame that finishes within one 400 ms slot, in bytes.
  /// [maxFrameBytes] when every frame fits, 0 when none does.
  int get maxBytesInSlot {
    for (var bytes = maxFrameBytes; bytes > 0; bytes--) {
      if (frameAirtimeMs(bytes) <= slotMs) return bytes;
    }
    return 0;
  }

  /// The first reason the firmware would refuse this plan, or null.
  /// Mirrors the firmware's own parser; the radio also checks that its
  /// chip can tune every channel, which the app can't know.
  FhssPlanError? get error {
    if (count < 2 || count > maxChannels) return FhssPlanError.channelCount;
    if (orderSeed < 0 || orderSeed > _maxSeed) return FhssPlanError.seed;
    if (spacingSeed < 0 || spacingSeed > _maxSeed) return FhssPlanError.seed;
    if (lowKhz < 137000 || highKhz > 2500000 || highKhz <= lowKhz) {
      return FhssPlanError.range;
    }
    if (bwHz <= 0) return FhssPlanError.bandwidth;
    if (bwHz * count > (highKhz - lowKhz) * 1000) {
      return FhssPlanError.channelsDoNotFit;
    }
    if (sf < 5 || sf > 12) return FhssPlanError.spreadingFactor;
    if (cr < 4 || cr > 8) return FhssPlanError.codingRate;
    if (spacingSeed != 0 && maxOffsetKhz == 0) {
      return FhssPlanError.spacingSeedNeedsRoom;
    }
    return null;
  }

  /// Ways this plan falls outside the US 902-928 MHz hopping rules.
  /// Empty for a plan that fits them as far as the app can tell.
  List<FhssAdvisory> get advisories => [
    if (lowKhz < 902000 || highKhz > 928000) FhssAdvisory.outsideUsBand,
    if (bwHz > 500000)
      FhssAdvisory.bandwidthTooWide
    else if (count < minimumUsChannels)
      FhssAdvisory.tooFewChannels,
    if (maxBytesInSlot < maxFrameBytes) FhssAdvisory.longPackets,
    if (spacingSeed != 0) FhssAdvisory.tightSpacing,
  ];

  /// Hopping channels the US rule asks for at this bandwidth: 50 below
  /// 250 kHz, 25 from 250 kHz up.
  int get minimumUsChannels => bwHz < 250000 ? 50 : 25;

  /// The plan as the firmware prints it, such as
  /// `50,1,902.000,928.000,125.000,7,5`. A zero spacing seed is left out.
  String get text {
    final spacing = spacingSeed == 0 ? '' : '$spacingSeed,';
    return '$count,$orderSeed,$spacing${_milli(lowKhz)},${_milli(highKhz)},'
        '${_milli(bwHz)},$sf,$cr';
  }

  /// The command that saves this plan and starts hopping.
  ///
  /// The firmware always starts a new plan in automatic mode, so follow
  /// and leader need [modeCommand] sent afterwards.
  String get setCommand => 'set fhss $text';

  /// Switches mode while keeping the saved plan. `off` returns the radio
  /// to its fixed frequency.
  static String modeCommand(FhssMode mode) => 'set fhss ${mode.keyword}';

  static const getCommand = 'get fhss';

  /// Reads a plan in any of the forms the firmware accepts:
  /// `count,low,high,bw,sf,cr`, with one or two seeds after the count.
  /// Returns null when the text isn't a plan. Doesn't check ranges; see
  /// [error].
  static FhssPlan? tryParse(String text) {
    final f = text.trim().split(',');
    if (f.length < 6 || f.length > 8) return null;
    final seeds = f.length - 6;
    final count = _whole(f[0]);
    final order = seeds >= 1 ? _seed(f[1], 1) : 1;
    final spacing = seeds == 2 ? _seed(f[2], 0) : 0;
    final low = _thousandths(f[seeds + 1]);
    final high = _thousandths(f[seeds + 2]);
    final bw = _thousandths(f[seeds + 3]);
    final sf = _whole(f[seeds + 4]);
    final cr = _whole(f[seeds + 5]);
    if (count == null ||
        order == null ||
        spacing == null ||
        low == null ||
        high == null ||
        bw == null ||
        sf == null ||
        cr == null) {
      return null;
    }
    return FhssPlan(
      count: count,
      orderSeed: order,
      spacingSeed: spacing,
      lowKhz: low,
      highKhz: high,
      bwHz: bw,
      sf: sf,
      cr: cr,
    );
  }

  static final _digits = RegExp(r'^\d{1,10}$');
  static final _decimal = RegExp(r'^(\d{1,7})(?:\.(\d{1,3}))?$');

  static int? _whole(String s) =>
      _digits.hasMatch(s.trim()) ? int.parse(s.trim()) : null;

  static int? _seed(String s, int fallback) {
    final t = s.trim();
    if (t.isEmpty || t == 'default') return fallback;
    return _whole(t);
  }

  /// "902.5" -> 902500: a value with up to three decimals, times 1000.
  static int? _thousandths(String s) {
    final m = _decimal.firstMatch(s.trim());
    if (m == null) return null;
    final fraction = (m[2] ?? '').padRight(3, '0');
    return int.parse(m[1]!) * 1000 + int.parse(fraction);
  }

  /// Reads what someone typed into a MHz or kHz field. Null when it
  /// isn't a number with at most three decimals.
  static int? parseThousandths(String s) => _thousandths(s);

  static String _milli(int v) =>
      '${v ~/ 1000}.${(v % 1000).toString().padLeft(3, '0')}';

  /// 902000 -> "902", 62500 -> "62.5": for showing in a text field.
  static String trimThousandths(int v) {
    final whole = v ~/ 1000;
    final rest = (v % 1000).toString().padLeft(3, '0');
    final trimmed = rest.replaceFirst(RegExp(r'0+$'), '');
    return trimmed.isEmpty ? '$whole' : '$whole.$trimmed';
  }

  @override
  bool operator ==(Object other) =>
      other is FhssPlan &&
      other.count == count &&
      other.orderSeed == orderSeed &&
      other.spacingSeed == spacingSeed &&
      other.lowKhz == lowKhz &&
      other.highKhz == highKhz &&
      other.bwHz == bwHz &&
      other.sf == sf &&
      other.cr == cr;

  @override
  int get hashCode =>
      Object.hash(count, orderSeed, spacingSeed, lowKhz, highKhz, bwHz, sf, cr);

  @override
  String toString() => 'FhssPlan($text)';
}

/// What the radio answered to `get fhss`.
class FhssStatus {
  const FhssStatus({
    required this.plan,
    required this.mode,
    required this.lock,
    this.slot,
    this.frequencyHz,
  });

  /// The saved plan. It is kept while hopping is off.
  final FhssPlan plan;
  final FhssMode mode;
  final FhssLock lock;

  /// Position in the hop cycle, when hopping.
  final int? slot;

  /// Frequency the radio is tuned to, when hopping.
  final int? frequencyHz;

  bool get active => mode != FhssMode.off;

  /// Reads a `get fhss` reply. While hopping it is the plan, mode, lock
  /// state, slot and frequency:
  ///
  ///     > 50,1,902.000,928.000,125.000,7,5 auto locked slot=3 hz=912140000 radio2=off
  ///
  /// With hopping off it is the saved plan followed by `off`.
  ///
  /// Returns null for anything else, which is what firmware without
  /// hopping support sends back.
  static FhssStatus? tryParse(String reply) {
    var text = reply.trim();
    if (!text.startsWith('>')) return null;
    text = text.substring(1).trim();
    final words = text.split(RegExp(r'\s+'));
    if (words.length < 2) return null;
    final plan = FhssPlan.tryParse(words[0]);
    final mode = FhssMode.fromKeyword(words[1]);
    if (plan == null || mode == null) return null;
    if (mode == FhssMode.off) {
      return FhssStatus(plan: plan, mode: mode, lock: FhssLock.off);
    }
    final lock = words.length > 2 ? FhssLock.fromKeyword(words[2]) : null;
    if (lock == null) return null;
    int? field(String name) {
      for (final w in words.skip(3)) {
        if (w.startsWith('$name=')) {
          return int.tryParse(w.substring(name.length + 1));
        }
      }
      return null;
    }

    return FhssStatus(
      plan: plan,
      mode: mode,
      lock: lock,
      slot: field('slot'),
      frequencyHz: field('hz'),
    );
  }
}

/// Whether a `set fhss` reply reports success. The firmware answers
/// `OK - FHSS auto, radio2 suspended` or `Err - ` and a reason.
/// Asks whether the firmware itself keeps to the US hopping rules.
const fhssRulesCommand = 'get fhss.rules';

/// Tells the firmware to keep to the US hopping rules, or not to.
String setFhssRulesCommand({required bool on}) =>
    'set fhss.rules ${on ? 'fcc' : 'off'}';

/// Whether the firmware keeps to the US rules, from its answer to
/// [fhssRulesCommand]. Null for any other answer: then it has no such switch.
bool? parseFhssRules(String reply) => switch (reply.trim()) {
  '> fcc' => true,
  '> off' => false,
  _ => null,
};

bool fhssReplyOk(String reply) => reply.trim().startsWith('OK');
