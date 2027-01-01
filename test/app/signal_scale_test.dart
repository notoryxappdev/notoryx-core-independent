import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_test.dart';
import 'package:notoryx_core/app/route_planner.dart';
import 'package:notoryx_core/app/signal_scale.dart';
import 'package:notoryx_core/screens/hexagons_screen.dart';
import 'package:notoryx_core/screens/wardrive_map.dart';
import 'package:notoryx_core/theme/core_palette.dart';
import 'package:notoryx_core/widgets/core_widgets.dart';

void main() {
  test('a signal rates the same everywhere', () {
    final p = blackoutPalette;
    for (final (db, grade) in [
      (12.0, SignalGrade.good),
      (-4.9, SignalGrade.good),
      (-5.0, SignalGrade.fair),
      (-11.9, SignalGrade.fair),
      (-12.0, SignalGrade.poor),
      (-20.0, SignalGrade.poor),
    ]) {
      expect(SignalGrade.of(db), grade, reason: '$db');
      expect(p.snr(db), [p.signal, p.warn, p.alert][grade.index]);
      expect(LinkQuality.fromSnr(db).name, grade.name);
      expect(ResponderSignal.fromSnr(db).index, grade.index);
      const sure = [12.0, -8.0, -20.0];
      expect(hexagonColor(db), hexagonColor(sure[grade.index]));
      expect(wardriveColor(db), wardriveColor(sure[grade.index]));
      final bars = SnrReading.barsFor(db);
      expect(bars, switch (grade) {
        SignalGrade.good => greaterThanOrEqualTo(3),
        SignalGrade.fair => 2,
        SignalGrade.poor => 1,
      });
    }
  });
}
