import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/battery_level.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/battery_type_field.dart';
import 'package:notoryx_core/screens/buzzer_tile.dart';

import '../support/connected_app.dart';

void main() {
  testWidgets('the buzzer switch stays put when the radio says no', (
    tester,
  ) async {
    var take = false;
    final app = await ConnectedApp.open(
      tester,
      prepare: (radio) {
        radio.versionCode = 14;
        final usual = radio.link.onSend!;
        radio.link.onSend = (frame) => frame[0] != CommandCode.runCliCommand
            ? usual(frame)
            : [
                [
                  ResponseCode.cliReply,
                  ...utf8.encode(
                    frame[1] == 0x67 ? '> off' : (take ? 'OK' : 'Error'),
                  ),
                ],
              ];
      },
      home: (_) => const Scaffold(body: BuzzerTile()),
    );
    final tile = find.byKey(const ValueKey('settings-buzzer'));
    bool on() => tester.widget<SwitchListTile>(tile).value;
    expect(on(), isFalse);
    await app.tap(tile);
    expect(on(), isFalse);
    expect(find.text('The radio didn’t change its buzzer.'), findsOneWidget);
    take = true;
    await app.tap(tile);
    expect(on(), isTrue);
    await app.close();
  });

  testWidgets('a battery type can be picked for the own radio', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (app) => Scaffold(body: OwnBatteryTypeTile(radioKey: app.radioKey)),
    );
    expect(find.textContaining('Not picked'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('own-battery-type')));
    await app.tap(find.text('LiFePO4').last);
    expect(
      await app.run(
        () => app.store.setting(ownBatteryTypeSetting(app.radioKey)),
      ),
      'lifepo4',
    );
    await app.close();
  });
}
