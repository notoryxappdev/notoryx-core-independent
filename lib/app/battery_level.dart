/// How full a radio's lithium cell is, from its voltage.
library;

import '../data/data.dart';
import '../radio/radio.dart';

/// Resting voltage of one lithium cell and the charge left, fullest first.
/// Between two points the charge is read off the straight line.
const _curve = [
  (4.18, 100),
  (4.05, 90),
  (3.95, 80),
  (3.87, 70),
  (3.82, 60),
  (3.78, 50),
  (3.74, 40),
  (3.70, 30),
  (3.65, 20),
  (3.55, 10),
  (3.30, 0),
];

/// The charge left at [volts], 0 to 100, or null for a reading no single
/// cell gives, such as a radio on USB power with no battery.
int? batteryPercent(double volts) {
  if (volts < 2.5 || volts > 4.5) return null;
  if (volts >= _curve.first.$1) return 100;
  for (var i = 1; i < _curve.length; i++) {
    final (low, lowCharge) = _curve[i];
    if (volts < low) continue;
    final (high, highCharge) = _curve[i - 1];
    final share = (volts - low) / (high - low);
    return (lowCharge + share * (highCharge - lowCharge)).round();
  }
  return 0;
}

/// The battery voltage in a radio's own telemetry, or null without one.
double? batteryVolts(TelemetrySample? sample) => sample == null
    ? null
    : decodeLpp(sample.data)
          .where((r) => r.kind == LppKind.voltage && r.channel == 1)
          .firstOrNull
          ?.value;
