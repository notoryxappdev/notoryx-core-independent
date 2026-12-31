/// How full a radio's lithium cell is, from its voltage, and what kind of
/// cell the person said each radio has.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'battery_curve.dart';
import 'connection.dart';

export 'battery_curve.dart' show BatteryChemistry;

/// Resting voltage of one lithium cell and the charge left, fullest first,
/// for a radio whose battery type nobody picked.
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
/// cell gives, such as a radio on USB power with no battery. [type] is the
/// battery type picked for the radio, if any.
int? batteryPercent(double volts, [BatteryChemistry? type]) {
  // LiFePO4 is empty at a voltage other cells never get down to.
  final lowest = type == BatteryChemistry.lifepo4 ? 2.0 : 2.5;
  if (!(volts >= lowest && volts <= 4.5)) return null;
  return chargeOnCurve(volts, type?.curve ?? _curve).round();
}

/// The battery voltage in a radio's own telemetry, or null without one.
double? batteryVolts(TelemetrySample? sample) => sample == null
    ? null
    : decodeLpp(sample.data)
          .where((r) => r.kind == LppKind.voltage && r.channel == 1)
          .firstOrNull
          ?.value;

/// Where the battery type picked for the person's own radio is kept.
/// Repeaters keep theirs with battery watch.
String ownBatteryTypeSetting(String radioKey) => 'battery_type_v1:$radioKey';

/// The battery type picked for one of the person's own radios, or null when
/// none was.
final ownBatteryTypeProvider = StreamProvider.family<BatteryChemistry?, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(ownBatteryTypeSetting(radioKey))
      .map((m) => BatteryChemistry.tryFrom(m['']))
      .distinct(),
);

/// Saves the battery type of one of the person's own radios; null goes back
/// to not picked.
Future<void> saveOwnBatteryType(
  MeshStore store,
  String radioKey,
  BatteryChemistry? type,
) => type == null
    ? store.removeSetting(ownBatteryTypeSetting(radioKey))
    : store.saveSetting(ownBatteryTypeSetting(radioKey), type.id);
