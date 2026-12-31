// Update a repeater: the guided page, against a scripted repeater. The
// Bluetooth scan is replaced; writing the firmware itself needs hardware.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_ota.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/ota_update_screen.dart';
import 'package:notoryx_core/screens/repeater_ota_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_repeater.dart';
import '../support/radio_frames.dart';

void main() {
  final ridge = PublicKey(List.filled(32, 0x42));
  late FakeRepeater repeater;
  late int scans;
  late List<BleTarget> nearby;

  setUp(() {
    repeater = FakeRepeater();
    scans = 0;
    nearby = const [
      BleTarget(deviceId: 'd1', label: 'Kitchen speaker', rssi: -50),
      BleTarget(deviceId: 'd2', label: 'AdaDFU', rssi: -61),
    ];
  });

  Future<ConnectedApp> open(
    WidgetTester tester, {
    bool withRepeater = true,
    bool canFlash = true,
    Locale locale = const Locale('en'),
    double textScale = 1,
    Duration wait = const Duration(seconds: 8),
  }) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      locale: locale,
      textScale: textScale,
      home: (_) => const RepeaterOtaScreen(),
      prepare: (radio) {
        if (withRepeater) {
          radio.contacts.add(
            contactFrame(
              'Ridge Relay',
              keyByte: 0x42,
              type: NodeType.repeater,
              lastModified: 11,
            ),
          );
          radio.servers[0x42] = (
            password: 'secret',
            status: repeaterStatusBlock(),
          );
        }
        radio.consoleAnswer = repeater.answer;
      },
      overrides: [
        repeaterReplyWaitProvider.overrideWithValue(wait),
        repeaterOtaCanFlashProvider.overrideWithValue(canFlash),
        repeaterOtaScanProvider.overrideWithValue(() {
          scans++;
          return Stream.fromIterable(nearby);
        }),
      ],
    );
  }

  Future<void> until(ConnectedApp app, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await app.settle(3);
    }
    expect(done(), isTrue, reason: 'never got there');
  }

  bool shown(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

  Future<void> pick(WidgetTester tester, ConnectedApp app) async {
    await tester.tap(find.byKey(const ValueKey('rota-repeater')));
    await app.settle(2);
    await tester.tap(find.text('Ridge Relay').last);
    await app.settle(2);
  }

  void makeAdmin(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(RepeaterOtaScreen)))
          .read(serverRolesProvider.notifier)
          .set(ridge.hex, ServerRole.admin);

  Future<void> pickAsAdmin(WidgetTester tester, ConnectedApp app) async {
    await pick(tester, app);
    makeAdmin(tester);
    await app.settle(2);
  }

  VoidCallback? startButton(WidgetTester tester) => tester
      .widget<FilledButton>(find.byKey(const ValueKey('rota-start')))
      .onPressed;

  Future<void> start(WidgetTester tester, ConnectedApp app) async {
    await tester.tap(find.byKey(const ValueKey('rota-start')));
    await app.settle(2);
    await tester.tap(find.byKey(const ValueKey('rota-confirm')));
    await app.settle(2);
    await until(app, () => shown('rota-start-result'));
  }

  String result(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('rota-start-result')))
      .data!;

  testWidgets('explains what will happen before anything is sent', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('Update a repeater'), findsOneWidget);
    expect(
      find.textContaining('leaves the mesh and stops passing messages on'),
      findsOneWidget,
    );
    expect(find.textContaining('a few metres at most'), findsOneWidget);
    expect(find.textContaining('nRF52'), findsOneWidget);
    expect(
      find.textContaining('may need a cable to bring it back'),
      findsOneWidget,
    );
    // The failure advice is on the page from the start.
    expect(find.textContaining('flash it from a computer'), findsOneWidget);
    expect(startButton(tester), isNull);
    expect(repeater.commands, isEmpty);
    await app.close();
  });

  testWidgets('with no repeaters in the contacts it says so', (tester) async {
    final app = await open(tester, withRepeater: false);
    expect(
      find.text(
        'There are no repeaters in your contacts. Add the repeater first.',
      ),
      findsOneWidget,
    );
    expect(startButton(tester), isNull);
    await app.close();
  });

  testWidgets('the admin password logs in and unlocks the start button', (
    tester,
  ) async {
    final app = await open(tester);
    await pick(tester, app);
    expect(startButton(tester), isNull);
    await tester.enterText(
      find.byKey(const ValueKey('rota-password')),
      'secret',
    );
    await tester.tap(find.byKey(const ValueKey('rota-login')));
    await app.settle(2);
    await until(app, () => shown('rota-logged-in'));
    expect(startButton(tester), isNotNull);
    expect(find.byKey(const ValueKey('rota-password')), findsNothing);
    await app.close();
  });

  testWidgets('cancelling the warning sends nothing', (tester) async {
    final app = await open(tester);
    await pickAsAdmin(tester, app);
    await tester.tap(find.byKey(const ValueKey('rota-start')));
    await app.settle(2);
    expect(find.text('Put Ridge Relay in update mode?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await app.settle(2);
    expect(repeater.commands, isEmpty);
    expect(scans, 0);
    await app.close();
  });

  testWidgets('after an OK it scans and lists the device in update mode', (
    tester,
  ) async {
    repeater.answers['start ota'] = 'OK - mac: AA:BB';
    final app = await open(tester);
    await pickAsAdmin(tester, app);
    await start(tester, app);
    expect(repeater.commands, ['start ota']);
    expect(
      result(tester),
      'The repeater answered: OK - mac: AA:BB. Now find it below.',
    );
    expect(scans, 1);
    await until(app, () => shown('rota-device-d2'));
    // Only devices that look like update mode, until asked for all.
    expect(shown('rota-device-d1'), isFalse);
    await tester.tap(find.byKey(const ValueKey('rota-show-all')));
    await app.settle(2);
    expect(shown('rota-device-d1'), isTrue);
    await app.close();
  });

  testWidgets('tapping the device hands over to the firmware update page', (
    tester,
  ) async {
    repeater.answers['start ota'] = 'OK';
    final app = await open(tester);
    await pickAsAdmin(tester, app);
    await start(tester, app);
    await until(app, () => shown('rota-device-d2'));
    await tester.tap(find.byKey(const ValueKey('rota-device-d2')));
    await app.settle(4);
    final page = tester.widget<OtaUpdateScreen>(find.byType(OtaUpdateScreen));
    expect(page.deviceId, 'd2');
    expect(page.deviceName, 'AdaDFU');
    expect(page.forRepeater, isTrue);
    expect(
      find.textContaining('made for this repeater’s board'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('a refusal shows the reply and does not scan', (tester) async {
    repeater.answers['start ota'] = 'ERR: not supported';
    final app = await open(tester);
    await pickAsAdmin(tester, app);
    await start(tester, app);
    expect(
      result(tester),
      'The repeater did not start update mode. It said: ERR: not supported',
    );
    expect(scans, 0);
    // The command is not sent a second time by itself.
    expect(repeater.commands, ['start ota']);
    await app.close();
  });

  testWidgets('no reply still looks for the device, once', (tester) async {
    repeater.silent.add('start ota');
    final app = await open(tester, wait: const Duration(milliseconds: 150));
    await pickAsAdmin(tester, app);
    await start(tester, app);
    expect(result(tester), startsWith('No reply.'));
    expect(repeater.commands, ['start ota']);
    expect(scans, 1);
    await app.close();
  });

  testWidgets('a scan that finds nothing says so, and can be run again', (
    tester,
  ) async {
    nearby = const [
      BleTarget(deviceId: 'd1', label: 'Kitchen speaker', rssi: -50),
    ];
    final app = await open(tester);
    await tester.tap(find.byKey(const ValueKey('rota-scan')));
    await app.settle(3);
    await until(app, () => shown('rota-none'));
    expect(find.text('No device in update mode was found.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('rota-scan')));
    await app.settle(3);
    expect(scans, 2);
    await app.close();
  });

  testWidgets('a device that cannot write firmware says what to use', (
    tester,
  ) async {
    final app = await open(tester, canFlash: false);
    expect(find.byKey(const ValueKey('rota-cant-flash')), findsOneWidget);
    expect(find.byKey(const ValueKey('rota-scan')), findsNothing);
    await app.close();
  });

  testWidgets('fits at large text in Japanese', (tester) async {
    final app = await open(tester, locale: const Locale('ja'), textScale: 2);
    await pickAsAdmin(tester, app);
    expect(find.text('リピーターを更新'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
