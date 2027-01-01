// The mesh health score: each part's points, the level, and which part to
// work on first.
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mesh_health.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  HealthInputs inputs({
    int repeaters = 3,
    int delivered = 0,
    int failed = 0,
    int packets = 12,
    double? snr = 6,
    int? noise,
    double? air,
  }) => (
    repeatersHeard: repeaters,
    delivered: delivered,
    failed: failed,
    packetsHeard: packets,
    medianSnr: snr,
    noiseFloor: noise,
    airPercent: air,
  );

  test('a busy mesh with good signal and no messages yet is strong', () {
    final h = meshHealth(inputs());
    // 35 + 18 (nothing sent yet) + 20 + 15.
    expect(h.score, 88);
    expect(h.level, HealthLevel.strong);
    expect(h.weakest, isNull);
  });

  test('every part at its best adds up to 100', () {
    final h = meshHealth(inputs(delivered: 5));
    expect(h.score, 100);
    expect(meshHealth(inputs(delivered: 5, noise: -118, air: 2)).score, 100);
  });

  test('nothing heard at all is poor, and repeaters are the first fix', () {
    final h = meshHealth(inputs(repeaters: 0, packets: 0, snr: null));
    // 0 + 18 + 0 + 8.
    expect(h.score, 26);
    expect(h.level, HealthLevel.poor);
    expect(h.weakest, HealthFactor.repeaters);
  });

  test('failed messages pull the score down and are named', () {
    final h = meshHealth(inputs(delivered: 1, failed: 3));
    expect(h.points[HealthFactor.delivery], 8); // 30 * 1/4, rounded
    expect(h.weakest, HealthFactor.delivery);
    expect(h.level, HealthLevel.good); // 35 + 8 + 20 + 15 = 78
  });

  test('signal bands', () {
    int signal(double? snr) =>
        meshHealth(inputs(snr: snr)).points[HealthFactor.signal]!;
    expect(signal(null), 8);
    expect(signal(9.5), 15);
    expect(signal(5), 15);
    expect(signal(0), 11);
    expect(signal(-7), 6);
    expect(signal(-12), 2);
  });

  test('repeater and activity bands', () {
    int repeaters(int n) =>
        meshHealth(inputs(repeaters: n)).points[HealthFactor.repeaters]!;
    int activity(int n) =>
        meshHealth(inputs(packets: n)).points[HealthFactor.activity]!;
    expect([0, 1, 2, 3, 9].map(repeaters), [0, 20, 28, 35, 35]);
    expect([0, 1, 2, 3, 9, 10].map(activity), [0, 8, 8, 14, 14, 20]);
  });

  test('levels change at 80, 55 and 30', () {
    // 35 + 18 + 14 + 15 = 82; then drop signal and activity step by step.
    expect(meshHealth(inputs(packets: 5)).level, HealthLevel.strong);
    // 35 + 18 + 0 + 2 = 55
    expect(meshHealth(inputs(packets: 0, snr: -20)).level, HealthLevel.good);
    // 0 + 18 + 8 + 6 = 32
    expect(
      meshHealth(inputs(repeaters: 0, packets: 1, snr: -5)).level,
      HealthLevel.weak,
    );
  });

  test('noise and a busy air count only when they are known', () {
    final unknown = meshHealth(inputs(delivered: 5));
    expect(unknown.points.keys, isNot(contains(HealthFactor.noise)));
    expect(unknown.points.keys, isNot(contains(HealthFactor.air)));

    final loud = meshHealth(inputs(delivered: 5, noise: -80));
    // 100 of 110.
    expect(loud.score, 91);
    expect(loud.weakest, HealthFactor.noise);
    final full = meshHealth(inputs(delivered: 5, noise: -118, air: 70));
    // 110 of 120.
    expect(full.score, 92);
    expect(full.weakest, HealthFactor.air);

    int noise(int dbm) =>
        meshHealth(inputs(noise: dbm)).points[HealthFactor.noise]!;
    int air(double p) => meshHealth(inputs(air: p)).points[HealthFactor.air]!;
    expect([-120, -115, -114, -105, -95, -94].map(noise), [10, 10, 8, 8, 4, 0]);
    expect([0.0, 9.9, 10.0, 25.0, 50.0].map(air), [10, 10, 7, 3, 0]);
  });

  group('the radio’s own figures', () {
    final now = DateTime(2026, 6, 1, 12);
    RadioStatsSample at(
      int minutesAgo, {
      int tx = 0,
      int rx = 0,
      int dbm = -110,
    }) => RadioStatsSample(
      id: 0,
      radioKey: 'r',
      at: now.subtract(Duration(minutes: minutesAgo)).millisecondsSinceEpoch,
      noiseFloor: dbm,
      lastRssi: -90,
      lastSnr: 5,
      txAirSeconds: tx,
      rxAirSeconds: rx,
    );

    test('the newest noise, unless it is old', () {
      expect(recentNoise(const [], now), isNull);
      expect(recentNoise([at(121)], now), isNull);
      expect(recentNoise([at(10, dbm: -90), at(20)], now), -90);
    });

    test('noise of 0 or more is no reading', () {
      expect(recentNoise([at(10, dbm: 0)], now), isNull);
      expect(recentNoise([at(10, dbm: 5)], now), isNull);
      expect(recentNoise([at(10, dbm: -1)], now), -1);
    });

    test('the busy share is between the last two figures', () {
      expect(airUse([at(5)], now), isNull);
      // 30 and 60 of 600 seconds.
      expect(airUse([at(40), at(15), at(5, tx: 30, rx: 60)], now), 15);
      // Two readings in one minute say nothing by themselves.
      expect(airUse([at(6, rx: 50), at(5, rx: 59)], now), isNull);
      expect(airUse([at(300), at(5, rx: 59)], now), isNull);
    });

    test('a restart or wild counters do no harm', () {
      expect(airUse([at(15, rx: 900), at(5, rx: 3)], now), isNull);
      expect(airUse([at(15), at(5, rx: 99999999)], now), 100);
    });
  });

  test('median', () {
    expect(median(const []), isNull);
    expect(median([3.0]), 3.0);
    expect(median([5.0, -1.0, 2.0]), 2.0);
    expect(median([4.0, 1.0, 3.0, 2.0]), 2.5);
  });
}
