import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/telemetry_alerts.dart';
import 'package:notoryx_core/app/units.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/telemetry_screen.dart';
import 'package:notoryx_core/screens/units_tiles.dart';

import '../support/connected_app.dart';

void main() {
  testWidgets('the two tiles change the units and keep them', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const Scaffold(
        body: Column(children: [DistanceUnitTile(), TemperatureUnitTile()]),
      ),
      overrides: [
        phoneRegionProvider.overrideWithValue(const Locale('de', 'DE')),
      ],
    );
    expect(
      find.text('Automatic, by this device’s region (km)'),
      findsOneWidget,
    );
    expect(
      find.text('Automatic, by this device’s region (°C)'),
      findsOneWidget,
    );
    await app.tap(find.byKey(const Key('distance-unit')));
    await app.tap(find.byKey(const Key('distance-unit-imperial')));
    expect(find.text('Imperial (mi, ft)'), findsOneWidget);
    await app.tap(find.byKey(const Key('temperature-unit')));
    await app.tap(find.byKey(const Key('temperature-unit-fahrenheit')));
    expect(find.text('°F'), findsOneWidget);
    expect(await app.run(() => app.store.setting(unitChoiceKey)), 'imperial');
    expect(
      await app.run(() => app.store.setting(temperatureChoiceKey)),
      'fahrenheit',
    );
    await app.close();
  });

  testWidgets('a limit is typed in Fahrenheit and kept in Celsius', (
    tester,
  ) async {
    const node = 'abababababababab';
    final app = await ConnectedApp.open(
      tester,
      home: (app) => TelemetryScreen(
        nodeKey: node,
        name: 'Hut',
        isSelf: false,
        type: NodeType.chat,
      ),
      before: (app) => app.store.saveTelemetry(app.radioKey, node, [
        2,
        LppKind.temperature.value,
        0,
        210,
      ]),
      overrides: [
        phoneRegionProvider.overrideWithValue(const Locale('en', 'US')),
      ],
    );
    expect(find.text('69.8°F'), findsWidgets);
    final set = find.byKey(const Key('alert-2-temperature'));
    await app.scrollTo(set);
    await app.tap(set);
    expect(find.text('°F'), findsWidgets);
    await tester.enterText(find.byKey(const Key('limit-above')), '70');
    await app.tap(find.byKey(const Key('limit-save')));
    expect(find.textContaining('70.0°F'), findsOneWidget);

    Future<double?> kept() => app
        .run(() async {
          final id = (radioKey: app.radioKey, nodeKey: node);
          final all = await app.store
              .watchSettingsWithPrefix(
                'telemetry_alert_v1:${id.radioKey}:${id.nodeKey}:',
              )
              .first;
          return RegExp(r'"above":([\d.]+)').firstMatch(all.values.single)?[1];
        })
        .then((v) => double.tryParse(v ?? ''));
    final first = await kept();
    expect(first, closeTo(21.1111, 0.001));

    // Opening and saving again moves nothing.
    await app.tap(set);
    expect(find.text('70'), findsOneWidget);
    await app.tap(find.byKey(const Key('limit-save')));
    expect(await kept(), first);
    expect(limitId(2, LppKind.temperature), '2:temperature');
    await app.close();
  });
}
