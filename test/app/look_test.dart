import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/app/battery_level.dart';
import 'package:notoryx_core/theme/core_palette.dart';

void main() {
  test('battery percent rises with the voltage and stays in range', () {
    expect(batteryPercent(2.5), 0);
    expect(batteryPercent(4.3), 100);
    var last = 0;
    for (var v = 3.0; v < 4.25; v += 0.05) {
      final now = batteryPercent(v)!;
      expect(now, inInclusiveRange(last, 100));
      last = now;
    }
  });

  for (final choice in AppThemeChoice.values) {
    test('${choice.name}: text is readable on its own surfaces', () {
      for (final b in Brightness.values) {
        final p =
            choice.palette ?? CorePalette.fromScheme(schemeFor(choice, b));
        for (final (what, ink, on) in [
          ('text on page', p.ink, p.page),
          ('text on card', p.ink, p.card),
          ('muted on card', p.muted, p.card),
          ('on accent', p.onAccent, p.accent),
          ('own bubble', p.onMine, p.mine),
          ('SOS button', readableOn(p.alert), p.alert),
        ]) {
          expect(
            contrastBetween(ink, on),
            greaterThanOrEqualTo(4.5),
            reason: '${choice.name} ${b.name}: $what',
          );
        }
      }
    });
  }
}
