import 'dart:ui';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/distance_text.dart';
import 'package:notoryx_core/app/range_rings.dart';
import 'package:notoryx_core/app/rule_text.dart';
import 'package:notoryx_core/app/rules.dart';
import 'package:notoryx_core/app/telemetry.dart';
import 'package:notoryx_core/app/units.dart';
import 'package:notoryx_core/app/zone_alerts.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/widgets/measure_controller.dart';

const imperialUnits = (
  distance: DistanceUnit.imperial,
  temperature: TemperatureUnit.fahrenheit,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  ProviderContainer container(MeshDatabase db, Locale region) {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        phoneRegionProvider.overrideWithValue(region),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('the region decides until the person does', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    Units at(String country) =>
        container(db, Locale('en', country)).read(unitsProvider);
    expect(at('US'), imperialUnits);
    expect(at('DE'), metricUnits);
    // Miles on the road, Celsius on the thermometer.
    expect(at('GB'), (
      distance: DistanceUnit.imperial,
      temperature: TemperatureUnit.celsius,
    ));
    expect(temperatureUnitFor(const Locale('es', 'PR')).symbol, '°F');
    expect(temperatureUnitFor(const Locale('en')).symbol, '°C');
    await pumpEventQueue(); // the saved choices are still being read
  });

  test('both choices are kept for the next start', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final first = container(db, const Locale('en', 'US'));
    final choices = first.read(unitChoicesProvider.notifier);
    await choices.setDistance(UnitChoice.metric);
    await choices.setTemperature(TemperatureChoice.celsius);
    expect(first.read(unitsProvider), metricUnits);

    final next = container(db, const Locale('en', 'US'));
    next.read(unitsProvider);
    await pumpEventQueue();
    expect(next.read(unitsProvider), metricUnits);
  });

  test('sensor values are shown in the chosen unit', () {
    expect(formatValue(LppKind.temperature, 21, imperialUnits), '69.8°F');
    expect(formatValue(LppKind.temperature, 21), '21.0°C');
    expect(formatValue(LppKind.altitude, 100, imperialUnits), '328 ft');
    expect(formatValue(LppKind.humidity, 45.5, imperialUnits), '45.5%');
    // A step is a difference: no 32 added.
    expect(formatStep(LppKind.temperature, 0.5, imperialUnits), '0.9°F');
    expect(
      readingText(
        const LppReading(1, LppKind.gps, [42.35, -87.9, 180]),
        imperialUnits,
      ),
      endsWith('· 591 ft'),
    );
  });

  test('a limit typed in Fahrenheit comes back as it was typed', () {
    for (var typed = -40.0; typed <= 120; typed += 0.5) {
      var stored = storedValue(LppKind.temperature, typed, imperialUnits);
      for (var i = 0; i < 20; i++) {
        final shown = fieldNumber(
          shownValue(LppKind.temperature, stored, imperialUnits),
        );
        expect(double.parse(shown), typed);
        stored = storedValue(
          LppKind.temperature,
          double.parse(shown),
          imperialUnits,
        );
      }
    }
    expect(fieldNumber(70), '70');
    expect(fieldNumber(100), '100');
    expect(fieldNumber(-0.001), '0');
  });

  test('lengths, limits and accuracy', () {
    const metric = DistanceUnit.metric, imperial = DistanceUnit.imperial;
    expect(shownLength(12430, metric), '12.43 km');
    expect(shownLength(640, metric), '640 m');
    expect(shownLength(12430, imperial), '7.72 mi');
    expect(shownLength(50, imperial), '160 ft');
    expect(shownLimit(200, imperial), '660 ft');
    expect(shownLimit(2000, imperial), '1.2 mi');
    expect(shownAccuracy(25, metric), '25 m');
    expect(shownAccuracy(25, imperial), '82 ft');
  });

  test('every limit on offer reads differently, in miles too', () {
    const radii = [50, 100, 200, 300, 500, 750, 1000, 2000, 5000, 10000];
    for (final unit in DistanceUnit.values) {
      final shown = {for (final r in radii) shownLimit(r.toDouble(), unit)};
      expect(shown, hasLength(radii.length));
    }
  });

  test('alerts and rules use the chosen unit', () {
    final l10n = alertStrings(const Locale('en'));
    expect(
      ruleConditionText(
        l10n,
        const AreaCondition(radius: 500),
        DistanceUnit.imperial,
      ),
      contains('1640 ft'),
    );
    const alert = (
      kind: ZoneAlertKind.offTrail,
      key: 'sam',
      name: 'Sam',
      zone: null,
      metres: 1609.344,
    );
    expect(
      zoneAlertText(l10n, alert, DistanceUnit.imperial).body,
      'Sam is 1 mi from the trail.',
    );
  });

  test('a typed height is read in metres and never drifts', () {
    final c = MeasureController(8848.86);
    addTearDown(c.dispose);
    c.showIn(DistanceUnit.imperial);
    expect(c.field.text, '29031.69');
    expect(c.unitName, 'ft');
    // Nothing was typed, so the value is exactly the one it started with.
    expect(c.metres, 8848.86);
    c.showIn(DistanceUnit.metric);
    expect(c.metres, 8848.86);
    c
      ..showIn(DistanceUnit.imperial)
      ..field.text = '100';
    expect(c.metres, closeTo(30.48, 1e-9));
    c.field.text = '12,5';
    expect(c.metres, closeTo(3.81, 1e-9));
    c.field.text = 'tall';
    expect(c.metres, isNull);

    final far = MeasureController(5000, far: true);
    addTearDown(far.dispose);
    far.showIn(DistanceUnit.metric);
    expect((far.field.text, far.unitName), ('5', 'km'));
  });
}
