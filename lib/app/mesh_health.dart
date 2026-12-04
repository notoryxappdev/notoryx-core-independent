import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'packet_log.dart';
import 'stale_nodes.dart';

/// The parts of the mesh health score, with the most points each can give.
enum HealthFactor {
  repeaters(35),
  delivery(30),
  activity(20),
  signal(15);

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
  };
  final score = points.values.fold(0, (a, b) => a + b);
  HealthFactor? weakest;
  var lowest = 2 / 3;
  for (final f in HealthFactor.values) {
    // Nothing sent yet is no news, not bad news.
    if (f == HealthFactor.delivery && sent == 0) continue;
    final share = points[f]! / f.maxPoints;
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
  ));
});
