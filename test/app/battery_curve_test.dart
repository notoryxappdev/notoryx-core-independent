import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/battery_curve.dart';
import 'package:notoryx_core/app/battery_level.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  test('every curve falls all the way, with at least ten points', () {
    for (final c in BatteryChemistry.values) {
      expect(c.curve.length, greaterThanOrEqualTo(10), reason: c.id);
      expect(c.curve.first.$2, 100);
      expect(c.curve.last.$2, 0);
      for (var i = 1; i < c.curve.length; i++) {
        expect(c.curve[i].$1, lessThan(c.curve[i - 1].$1), reason: c.id);
        expect(c.curve[i].$2, lessThan(c.curve[i - 1].$2), reason: c.id);
      }
    }
  });

  test('reads between two points, and stops at both ends', () {
    const curve = [(4.0, 100), (3.0, 0)];
    expect(chargeOnCurve(3.25, curve), closeTo(25, 0.01));
    expect(chargeOnCurve(5, curve), 100);
    expect(chargeOnCurve(1, curve), 0);
  });

  test('without a picked type the percent is what it always was', () {
    expect(batteryPercent(4.18), 100);
    expect(batteryPercent(3.78), 50);
    expect(batteryPercent(3.55), 10);
    expect(batteryPercent(3.30), 0);
    expect(batteryPercent(2.4), isNull);
    expect(batteryPercent(5), isNull);
    expect(batteryPercent(double.nan), isNull);
  });

  test('the picked type changes the percent', () {
    expect(batteryPercent(3.26, BatteryChemistry.lifepo4), 50);
    expect(batteryPercent(3.26), 0);
    expect(batteryPercent(2.3, BatteryChemistry.lifepo4), 0);
    expect(batteryPercent(4.2, BatteryChemistry.lipoHv), lessThan(90));
    expect(batteryPercent(4.2, BatteryChemistry.lipo), 100);
  });

  test(
    'the type of an own radio is saved per radio and can be undone',
    () async {
      final db = MeshDatabase.inMemory();
      final store = MeshStore(db);
      await saveOwnBatteryType(store, 'aa', BatteryChemistry.lifepo4);
      expect(await store.setting(ownBatteryTypeSetting('aa')), 'lifepo4');
      expect(await store.setting(ownBatteryTypeSetting('bb')), isNull);
      await saveOwnBatteryType(store, 'aa', null);
      expect(await store.setting(ownBatteryTypeSetting('aa')), isNull);
      expect(BatteryChemistry.tryFrom('from the future'), isNull);
      await db.close();
    },
  );
}
