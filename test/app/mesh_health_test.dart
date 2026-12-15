// The mesh health score: each part's points, the level, and which part to
// work on first.
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mesh_health.dart';

void main() {
  HealthInputs inputs({
    int repeaters = 3,
    int delivered = 0,
    int failed = 0,
    int packets = 12,
    double? snr = 6,
  }) => (
    repeatersHeard: repeaters,
    delivered: delivered,
    failed: failed,
    packetsHeard: packets,
    medianSnr: snr,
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
    expect(
      HealthFactor.values.fold<int>(0, (sum, f) => sum + f.maxPoints),
      100,
    );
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

  test('median', () {
    expect(median(const []), isNull);
    expect(median([3.0]), 3.0);
    expect(median([5.0, -1.0, 2.0]), 2.0);
    expect(median([4.0, 1.0, 3.0, 2.0]), 2.5);
  });
}
