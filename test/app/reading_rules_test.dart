import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/reading_rules.dart';
import 'package:notoryx_core/radio/radio.dart';

const _nobody = 0, _chosen = 1, _everyone = 2;
const _all = contactFlagBattery | contactFlagLocation | contactFlagSensors;

void main() {
  ReadingRule rule(ReadingKind kind, int base, int other, int flags) =>
      readingRule(kind, (
        base: base,
        location: other,
        environment: other,
      ), flags);

  test('the battery level goes by the radio’s setting for it', () {
    for (final (mode, expected) in [
      (_nobody, ReadingRule.nobody),
      (_chosen, ReadingRule.theirs),
      (_everyone, ReadingRule.everyone),
    ]) {
      expect(rule(ReadingKind.battery, mode, _chosen, 0), expected);
    }
  });

  test('position and sensors only go out with the battery level', () {
    for (final kind in [ReadingKind.position, ReadingKind.sensors]) {
      expect(rule(kind, _everyone, _nobody, _all), ReadingRule.nobody);
      expect(rule(kind, _everyone, _everyone, 0), ReadingRule.everyone);
      expect(rule(kind, _everyone, _chosen, 0), ReadingRule.theirs);
      // The radio gives nobody the battery level, so this never goes out.
      expect(rule(kind, _nobody, _everyone, _all), ReadingRule.needsBattery);
      expect(rule(kind, _nobody, _chosen, _all), ReadingRule.needsBattery);
      // They just don't have it, and no switch of this kind changes that.
      expect(rule(kind, _chosen, _everyone, 0), ReadingRule.needsBattery);
      expect(
        rule(kind, _chosen, _everyone, contactFlagBattery),
        ReadingRule.everyone,
      );
      // Turning it on brings the battery level along.
      expect(rule(kind, _chosen, _chosen, 0), ReadingRule.theirs);
      // Left on without it, by another app.
      expect(rule(kind, _chosen, _chosen, kind.flag), ReadingRule.needsBattery);
    }
  });

  test('a switch brings along, or takes with it, what goes out together', () {
    int flip(int flags, ReadingKind kind, bool on, [int mode = _chosen]) =>
        withReading(flags, kind, on: on, batteryMode: mode);
    expect(
      flip(0, ReadingKind.position, true),
      contactFlagBattery | contactFlagLocation,
    );
    expect(
      flip(_all, ReadingKind.position, false),
      contactFlagBattery | contactFlagSensors,
    );
    expect(flip(_all, ReadingKind.battery, false), 0);
    // The radio gives everyone the battery level, so the others still work.
    expect(
      flip(_all, ReadingKind.battery, false, _everyone),
      contactFlagLocation | contactFlagSensors,
    );
    // Other flags, such as the star, stay.
    expect(flip(_all | 1, ReadingKind.battery, false), 1);
  });
}
