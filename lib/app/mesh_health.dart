import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'packet_log.dart';
import 'radio_stats.dart';
import 'stale_nodes.dart';

/// The parts of the mesh health score, with the most points each can give.
enum HealthFactor {
  repeaters(35),
  delivery(30),
  activity(20),
  signal(15),

  /// These two count only once the radio has told its figures.
  noise(10),
  air(10);

  const HealthFactor(this.maxPoints);

  final int maxPoints;
}

/// How the score reads in words.
enum HealthLevel { strong, good, weak, poor }

/// What the score is worked out from.
typedef HealthInputs = ({
  /// Repeaters whose last advert came in the last day.
  int repeatersHeard,

  /// Direct messages sent in the last day that were delivered.
  int delivered,

  /// Direct messages sent in the last day that failed.
  int failed,

  /// Packets the radio heard in the last [MeshHealth.activityWindow].
  int packetsHeard,

  /// The middle SNR of those packets, or null when none were heard.
  double? medianSnr,

  /// The background noise in dBm, or null when the radio didn't tell it
  /// lately.
  int? noiseFloor,

  /// How much of the time there was something on the air, in percent, or
  /// null when that isn't known.
  double? airPercent,
});

/// A 0 to 100 answer to "will a message get through from here right now?",
/// worked out on this device from what the radio has heard. Nothing is sent.
class MeshHealth {
  const MeshHealth({
    required this.score,
    required this.level,
    required this.points,
    required this.inputs,
    required this.weakest,
  });

  /// How far back repeaters and sent messages count.
  static const recentWindow = Duration(days: 1);

  /// How far back heard packets count.
  static const activityWindow = Duration(minutes: 15);

  final int score;
  final HealthLevel level;
  final Map<HealthFactor, int> points;
  final HealthInputs inputs;

  /// The part furthest below its best, or null when every part is at least
  /// two thirds of the way there. Delivery only counts once something was
  /// sent.
  final HealthFactor? weakest;
}

/// Works out the score from [i]. Pure, so tests can pin every case.
MeshHealth meshHealth(HealthInputs i) {
  final sent = i.delivered + i.failed;
  final snr = i.medianSnr;
  final points = <HealthFactor, int>{
    HealthFactor.repeaters: switch (i.repeatersHeard) {
      <= 0 => 0,
      1 => 20,
      2 => 28,
      _ => 35,
    },
    // No messages sent yet: neither good nor bad news.
    HealthFactor.delivery: sent == 0 ? 18 : (30 * i.delivered / sent).round(),
    HealthFactor.activity: switch (i.packetsHeard) {
      <= 0 => 0,
      <= 2 => 8,
      <= 9 => 14,
      _ => 20,
    },
    HealthFactor.signal: switch (snr) {
      null => 8,
      >= 5 => 15,
      >= 0 => 11,
      >= -7 => 6,
      _ => 2,
    },
    if (i.noiseFloor case final dbm?)
      HealthFactor.noise: switch (dbm) {
        <= -115 => 10,
        <= -105 => 8,
        <= -95 => 4,
        _ => 0,
      },
    if (i.airPercent case final percent?)
      HealthFactor.air: switch (percent) {
        < 10 => 10,
        < 25 => 7,
        < 50 => 3,
        _ => 0,
      },
  };
  // Out of what is known, so a radio that tells less isn't marked down.
  final most = points.keys.fold(0, (sum, f) => sum + f.maxPoints);
  final score = (100 * points.values.fold(0, (a, b) => a + b) / most).round();
  HealthFactor? weakest;
  var lowest = 2 / 3;
  for (final f in HealthFactor.values) {
    // Nothing sent yet is no news, not bad news.
    if (f == HealthFactor.delivery && sent == 0) continue;
    final has = points[f];
    if (has == null) continue;
    final share = has / f.maxPoints;
    if (share < lowest) {
      lowest = share;
      weakest = f;
    }
  }
  return MeshHealth(
    score: score,
    level: switch (score) {
      >= 80 => HealthLevel.strong,
      >= 55 => HealthLevel.good,
      >= 30 => HealthLevel.weak,
      _ => HealthLevel.poor,
    },
    points: points,
    inputs: i,
    weakest: weakest,
  );
}

/// How far back the radio's own figures count. It is asked at least once an
/// hour.
const _figuresWindow = Duration(hours: 2);

List<RadioStatsSample> _recent(List<RadioStatsSample> samples, DateTime now) =>
    [
      for (final s in samples)
        if (now.difference(DateTime.fromMillisecondsSinceEpoch(s.at)).abs() <=
            _figuresWindow)
          s,
    ]..sort((a, b) => a.at.compareTo(b.at));

/// The newest background noise in [samples], unless it is too long ago. A
/// radio that hasn't measured it yet says 0, which is no reading.
int? recentNoise(List<RadioStatsSample> samples, DateTime now) {
  final noise = _recent(samples, now).lastOrNull?.noiseFloor;
  return noise == null || noise >= 0 ? null : noise;
}

/// How much of the time the radio was sending or receiving between its last
/// two figures, in percent. Null without two, or when it restarted between
/// them, as it counts from zero then.
double? airUse(List<RadioStatsSample> samples, DateTime now) {
  final recent = _recent(samples, now);
  if (recent.length < 2) return null;
  final b = recent.last;
  // At least a few minutes apart: one long message says nothing.
  final a = recent.reversed
      .where((s) => b.at - s.at >= const Duration(minutes: 4).inMilliseconds)
      .firstOrNull;
  if (a == null ||
      b.txAirSeconds < a.txAirSeconds ||
      b.rxAirSeconds < a.rxAirSeconds) {
    return null;
  }
  final busy =
      b.txAirSeconds - a.txAirSeconds + b.rxAirSeconds - a.rxAirSeconds;
  return (100000 * busy / (b.at - a.at)).clamp(0, 100).toDouble();
}

/// The middle value of [values], or null when there are none.
double? median(Iterable<double> values) {
  final sorted = values.toList()..sort();
  if (sorted.isEmpty) return null;
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

/// The time the score is worked out at. Tests replace this.
final healthClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Direct messages sent from [radioKey] in the last day.
final recentOutgoingProvider = StreamProvider.family<List<Message>, String>((
  ref,
  radioKey,
) {
  final since = ref
      .read(healthClockProvider)()
      .subtract(MeshHealth.recentWindow);
  return ref
      .watch(storeProvider)
      .watchOutgoingDirectSince(radioKey, since.millisecondsSinceEpoch);
});

/// The connected radio's mesh health, or null with no radio connected.
final meshHealthProvider = Provider<MeshHealth?>((ref) {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) return null;
  final key = state.radio.key;
  final now = ref.read(healthClockProvider)();
  final contacts = ref.watch(contactsProvider(key)).value ?? const [];
  final sent = ref.watch(recentOutgoingProvider(key)).value ?? const [];
  final packets = ref.watch(packetLogProvider);
  final stats = ref.watch(radioStatsHistoryProvider(key)).value ?? const [];

  final dayAgo = now.subtract(MeshHealth.recentWindow);
  final repeaters = contacts.where((c) {
    if (c.type != NodeType.repeater.value) return false;
    final heard = plausibleHeard(advertTime(c.lastAdvert), now);
    return heard != null && heard.isAfter(dayAgo);
  }).length;
  final recentPackets = [
    for (final p in packets)
      if (now.difference(p.at) <= MeshHealth.activityWindow) p,
  ];
  return meshHealth((
    repeatersHeard: repeaters,
    delivered: sent.where((m) => m.status == MessageStatus.delivered).length,
    failed: sent.where((m) => m.status == MessageStatus.failed).length,
    packetsHeard: recentPackets.length,
    medianSnr: median(recentPackets.map((p) => p.snr)),
    noiseFloor: recentNoise(stats, now),
    airPercent: airUse(stats, now),
  ));
});
