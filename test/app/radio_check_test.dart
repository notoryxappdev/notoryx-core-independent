import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/radio_check.dart';
import 'package:notoryx_core/presets/area_preset.dart';

RadioSettings _s(double mhz, double khz, int sf, [int cr = 5]) =>
    (frequencyMhz: mhz, bandwidthKhz: khz, spreadingFactor: sf, codingRate: cr);

void main() {
  final known = [_s(910.525, 62.5, 7), _s(869.618, 62.5, 8)];

  test('a zero anywhere that matters is unusable', () {
    for (final s in [_s(0, 62.5, 7), _s(910, 0, 7), _s(910, 62.5, 0)]) {
      expect(checkRadioSettings(s, known), RadioTrouble.unusable);
      expect(checkRadioSettings(s, const []), RadioTrouble.unusable);
    }
  });

  test('settings in a list are fine, whatever the coding rate', () {
    expect(checkRadioSettings(_s(910.525, 62.5, 7, 8), known), isNull);
    // Half a kHz, and 50 Hz of bandwidth, still count as the same.
    expect(checkRadioSettings(_s(910.5255, 62.5, 7), known), isNull);
    expect(checkRadioSettings(_s(910.525, 62.55, 7), known), isNull);
  });

  test('anything further off is unknown', () {
    for (final s in [
      _s(910.526, 62.5, 7),
      _s(910.525, 62.6, 7),
      _s(910.525, 62.5, 8),
    ]) {
      expect(checkRadioSettings(s, known), RadioTrouble.unknown);
    }
    // With no list to compare with, nothing can be said.
    expect(checkRadioSettings(_s(1, 1, 1), const []), isNull);
  });
}
