import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/bluetooth_switch.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/connection_error_help.dart';
import 'package:notoryx_core/screens/troubleshooting_screen.dart';
import 'package:universal_ble/universal_ble.dart' show AvailabilityState;

const _turnOn = ValueKey('bluetooth-turn-on');
const _details = ValueKey('error-details');

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget child, {
    List<Override> overrides = const [],
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    ),
  );

  testWidgets('Bluetooth can be turned on, and then the search goes on', (
    tester,
  ) async {
    var on = false, done = 0;
    await show(
      tester,
      ScanProblem(
        error: const BluetoothUnavailable(AvailabilityState.poweredOff),
        onRetry: () => done++,
      ),
      overrides: [bluetoothSwitchProvider.overrideWithValue(() async => on)],
    );
    expect(find.text('Bluetooth is off. Turn it on.'), findsOneWidget);
    await tester.tap(find.byKey(_turnOn));
    await tester.pumpAndSettle();
    expect(done, 0);
    expect(find.textContaining('Bluetooth is still off'), findsOneWidget);
    on = true;
    await tester.tap(find.byKey(_turnOn));
    await tester.pumpAndSettle();
    expect(done, 1);
  });

  testWidgets('there is no such button where the app can’t ask', (
    tester,
  ) async {
    await show(
      tester,
      ConnectionErrorHelp(
        error: BluetoothUnavailable.off,
        onBluetoothOn: () {},
      ),
      overrides: [bluetoothSwitchProvider.overrideWithValue(null)],
    );
    expect(find.byKey(_turnOn), findsNothing);
  });

  testWidgets('without the right to Bluetooth it leads to the settings', (
    tester,
  ) async {
    var opened = 0;
    await show(
      tester,
      ScanProblem(
        error: const BluetoothUnavailable(AvailabilityState.unauthorized),
        onRetry: () {},
      ),
      overrides: [
        phoneSettingsProvider.overrideWithValue(() async => opened++),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('bluetooth-settings')));
    expect(opened, 1);
    expect(find.byKey(_details), findsNothing);
  });

  testWidgets('what the system said stands under details only', (tester) async {
    await show(
      tester,
      ScanProblem(error: StateError('code 133'), onRetry: () {}),
    );
    expect(find.textContaining('133'), findsNothing);
    await tester.tap(find.byKey(_details));
    await tester.pumpAndSettle();
    expect(find.textContaining('133'), findsOneWidget);
  });
}
