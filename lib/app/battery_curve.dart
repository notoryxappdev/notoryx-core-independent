/// How the resting voltage of a lithium cell follows the charge left in it,
/// for the kinds of cell found in radios and repeaters.
library;

/// What a battery is made of, which decides how full a voltage is.
enum BatteryChemistry {
  nmc('nmc', 3.00, 4.20, [
    (4.20, 100),
    (4.08, 90),
    (3.98, 80),
    (3.89, 70),
    (3.80, 60),
    (3.72, 50),
    (3.65, 40),
    (3.60, 30),
    (3.54, 20),
    (3.42, 10),
    (3.00, 0),
  ]),
  lipo('lipo', 3.00, 4.20, [
    (4.20, 100),
    (4.11, 90),
    (4.02, 80),
    (3.95, 70),
    (3.87, 60),
    (3.84, 50),
    (3.80, 40),
    (3.77, 30),
    (3.73, 20),
    (3.69, 10),
    (3.27, 0),
  ]),
  lipoHv('lipo_hv', 3.00, 4.35, [
    (4.35, 100),
    (4.24, 90),
    (4.13, 80),
    (4.03, 70),
    (3.94, 60),
    (3.87, 50),
    (3.82, 40),
    (3.78, 30),
    (3.74, 20),
    (3.69, 10),
    (3.30, 0),
  ]),
  // Rests at about 3.4 V when full; 3.65 V is only seen on the charger.
  lifepo4('lifepo4', 2.60, 3.65, [
    (3.40, 100),
    (3.35, 90),
    (3.32, 80),
    (3.30, 70),
    (3.27, 60),
    (3.26, 50),
    (3.25, 40),
    (3.22, 30),
    (3.20, 20),
    (3.00, 10),
    (2.50, 0),
  ]);

  const BatteryChemistry(this.id, this.empty, this.full, this.curve);

  /// How it is saved. Never change one.
  final String id;

  /// Volts of one cell when empty and when fully charged.
  final double empty;
  final double full;

  /// Typical resting volts of one cell and the percent left, fullest first.
  /// Cells differ, and one that is charging or sending reads higher or
  /// lower, so what comes out is an estimate.
  final List<(double, int)> curve;

  static BatteryChemistry from(Object? id) => tryFrom(id) ?? nmc;

  /// The type saved as [id], or null for none or one this version doesn't
  /// know.
  static BatteryChemistry? tryFrom(Object? id) =>
      values.where((c) => c.id == id).firstOrNull;
}

/// The charge left at [volts] on [curve], 0 to 100, read off the straight
/// line between the two nearest points.
double chargeOnCurve(double volts, List<(double, int)> curve) {
  if (volts >= curve.first.$1) return 100;
  for (var i = 1; i < curve.length; i++) {
    final (low, lowCharge) = curve[i];
    if (volts < low) continue;
    final (high, highCharge) = curve[i - 1];
    final share = (volts - low) / (high - low);
    return lowCharge + share * (highCharge - lowCharge);
  }
  return 0;
}
