// Troubleshooting: the checks really check, and lead to what puts it right.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo.dart';
import 'package:notoryx_core/app/troubleshooting.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/connect_screen.dart';
import 'package:notoryx_core/screens/route_screen.dart';
import 'package:notoryx_core/screens/troubleshooting_screen.dart';

import '../support/connected_app.dart';
import '../support/scripted_radio.dart';

final en = lookupAppLocalizations(const Locale('en'));

void main() {
  late BluetoothAccess bluetooth;
  late int settingsOpened;
  late DateTime now;

  setUp(() {
    bluetooth = BluetoothAccess.on;
    settingsOpened = 0;
    now = DateTime.now();
  });

  Future<ConnectedApp> open(
    WidgetTester tester,
    Trouble trouble, {
    Future<void> Function(ConnectedApp)? before,
    void Function(ScriptedRadio)? prepare,
  }) {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      before: before,
      prepare: prepare,
      clock: () => now,
      overrides: [
        // Not the USB ports of the computer the test runs on.
        radioConnectorProvider.overrideWithValue(const DemoConnector()),
        bluetoothAccessProvider.overrideWithValue(() async => bluetooth),
        phoneSettingsProvider.overrideWithValue(() async => settingsOpened++),
      ],
      home: (_) => TroubleScreen(trouble),
    );
  }

  Finder card(CheckId id) => find.byKey(ValueKey('check-${id.name}'));
  Finder within(CheckId id, String text) =>
      find.descendant(of: card(id), matching: find.textContaining(text));

  /// The first contact the radio has, written to just now.
  Future<Contact> write(ConnectedApp app) async {
    final contact = (await app.store.contacts(app.radioKey)).first;
    await app.store.saveOutgoing(
      app.radioKey,
      thread: 'd:${contact.publicKey}',
      body: 'hello',
      sentAt: now.millisecondsSinceEpoch ~/ 1000,
    );
    return contact;
  }

  test('begins at the first problem, or else at what can’t be checked', () {
    const ok = TroubleCheck(CheckId.connected, CheckState.ok);
    const unknown = TroubleCheck(CheckId.antenna, CheckState.unknown);
    const bad = TroubleCheck(CheckId.area, CheckState.problem);
    expect(startHere(const [ok, unknown, bad]), CheckId.area);
    expect(startHere(const [ok, unknown]), CheckId.antenna);
    expect(startHere(const [ok]), isNull);
  });

  testWidgets('no route and not heard name the person, and lead there', (
    tester,
  ) async {
    late Contact contact;
    final app = await open(
      tester,
      Trouble.notDelivered,
      before: (app) async {
        contact = await write(app);
        await (app.db.update(
          app.db.contacts,
        )..where((c) => c.publicKey.equals(contact.publicKey))).write(
          const ContactsCompanion(
            outPathLength: Value(0xFF),
            lastAdvert: Value(1000),
          ),
        );
      },
    );
    await app.settle();
    expect(within(CheckId.connected, en.trblOk), findsOneWidget);
    expect(within(CheckId.route, en.trblStart), findsOneWidget);
    expect(within(CheckId.route, contact.name), findsOneWidget);
    expect(within(CheckId.heardLately, contact.name), findsOneWidget);
    await app.tap(within(CheckId.route, en.routeButton));
    expect(find.byType(RouteScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('with nobody written to, there is nothing to judge', (
    tester,
  ) async {
    final app = await open(tester, Trouble.notDelivered);
    expect(within(CheckId.route, en.trblNoOne), findsOneWidget);
    expect(within(CheckId.route, en.trblProblem), findsNothing);
    expect(find.text(en.trblNoProblem), findsOneWidget);
    await app.close();
  });

  testWidgets('the cover names nobody', (tester) async {
    late Contact contact;
    final app = await open(
      tester,
      Trouble.notDelivered,
      before: (app) async => contact = await write(app),
    );
    ProviderScope.containerOf(tester.element(find.byType(TroubleScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(find.textContaining(contact.name), findsNothing);
    expect(within(CheckId.route, en.trblNoOne), findsOneWidget);
    await app.close();
  });

  testWidgets('can’t connect: looks at Bluetooth and leads to its switch', (
    tester,
  ) async {
    bluetooth = BluetoothAccess.off;
    final app = await open(tester, Trouble.cannotConnect);
    await app.setConnected(false);
    expect(within(CheckId.connected, en.trblProblem), findsOneWidget);
    expect(within(CheckId.bluetooth, en.trblBtOff), findsOneWidget);
    expect(within(CheckId.nearby, en.trblUnknown), findsOneWidget);
    await app.tap(within(CheckId.bluetooth, en.trblPhoneSettings));
    expect(settingsOpened, 1);
    bluetooth = BluetoothAccess.denied;
    await app.tap(find.byTooltip(en.reachCheckNow));
    expect(within(CheckId.bluetooth, en.trblBtDenied), findsOneWidget);
    bluetooth = BluetoothAccess.on;
    await app.tap(find.byTooltip(en.reachCheckNow));
    expect(within(CheckId.bluetooth, en.trblOk), findsOneWidget);
    await app.tap(within(CheckId.connected, en.connectARadio));
    expect(find.byType(ConnectScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('a connected radio proves it is on and free', (tester) async {
    final app = await open(tester, Trouble.cannotConnect);
    for (final id in [CheckId.connected, CheckId.nearby, CheckId.otherApp]) {
      expect(within(id, en.trblOk), findsOneWidget);
    }
    expect(find.text(en.trblStart), findsNothing);
    await app.close();
  });

  Future<void> noise(ConnectedApp app, int dbm, DateTime at) => app.db
      .into(app.db.radioStatsSamples)
      .insert(
        RadioStatsSamplesCompanion.insert(
          radioKey: app.radioKey,
          at: at.millisecondsSinceEpoch,
          noiseFloor: dbm,
          lastRssi: -90,
          lastSnr: 5,
          txAirSeconds: 0,
          rxAirSeconds: 0,
        ),
      );

  testWidgets('hear nobody: says when it is too noisy', (tester) async {
    final app = await open(
      tester,
      Trouble.hearNobody,
      before: (app) => noise(app, -92, now),
    );
    expect(within(CheckId.noise, en.trblNoiseBad('-92')), findsOneWidget);
    // Never sent without: always there to be looked at.
    expect(within(CheckId.antenna, en.trblAntennaHow), findsOneWidget);
    await app.close();
  });

  testWidgets('hear nobody: an old noise reading isn’t used', (tester) async {
    final app = await open(
      tester,
      Trouble.hearNobody,
      before: (app) =>
          noise(app, -80, now.subtract(const Duration(minutes: 20))),
    );
    expect(within(CheckId.noise, '-80'), findsNothing);
    await app.close();
  });

  testWidgets('an hour of silence is a problem, a minute isn’t', (
    tester,
  ) async {
    final app = await open(tester, Trouble.hearNobody);
    expect(within(CheckId.inRange, en.trblUnknown), findsOneWidget);
    ProviderScope.containerOf(tester.element(find.byType(TroubleScreen)))
        .read(connectionLogProvider)
        .add('state: connected to Ridge Relay');
    now = now.add(const Duration(hours: 2));
    await app.tap(find.byTooltip(en.reachCheckNow));
    expect(within(CheckId.inRange, en.trblInRangeBad), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await app.close();
  });
}
