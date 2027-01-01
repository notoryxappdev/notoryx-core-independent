import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/troubleshooting.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/generated/app_localizations.dart';
import 'package:notoryx_core/radio/radio.dart' show RadioLink;
import 'package:notoryx_core/screens/connect_screen.dart';
import 'package:notoryx_core/screens/troubleshooting_screen.dart';

class _NoRadios implements RadioConnector {
  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => const Stream.empty();

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) => throw UnimplementedError();
}

Radio _radio(String key, String name, DateTime last) => Radio(
  publicKey: key * 8,
  name: name,
  lastConnectedAt: last.millisecondsSinceEpoch,
  contactsSince: 0,
);

void main() {
  Future<void> show(WidgetTester tester, List<Radio> saved) async {
    final db = MeshDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storeProvider.overrideWithValue(MeshStore(db)),
          radioConnectorProvider.overrideWithValue(_NoRadios()),
          savedRadiosProvider.overrideWith((ref) => Stream.value(saved)),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('saved radios with the same name show key and date', (
    tester,
  ) async {
    await show(tester, [
      _radio('aabbccdd', 'Base', DateTime(2026, 12, 15)),
      _radio('11223344', 'Base', DateTime(2026, 11, 26)),
      _radio('55667788', 'Field', DateTime(2026, 11, 2)),
    ]);
    await tester.scrollUntilVisible(
      find.text('Read chats, contacts and the map, no radio'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(
      find.text('Radio aabbccdd · last connected Dec 15, 2026'),
      findsOneWidget,
    );
    expect(
      find.text('Radio 11223344 · last connected Nov 26, 2026'),
      findsOneWidget,
    );
    expect(
      find.text('Read chats, contacts and the map, no radio'),
      findsOneWidget,
      reason: 'a name used once needs no key',
    );
    // The store tidies up its watchers a moment after the page is gone.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a connection that failed leads to the checks', (tester) async {
    final db = MeshDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storeProvider.overrideWithValue(MeshStore(db)),
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(_NoRadios()),
          savedRadiosProvider.overrideWith((ref) => Stream.value(const [])),
          connectionProvider.overrideWith(_Failed.new),
          bluetoothAccessProvider.overrideWithValue(
            () async => BluetoothAccess.off,
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Troubleshooting'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.widget<TroubleScreen>(find.byType(TroubleScreen)).trouble,
      Trouble.cannotConnect,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

class _Failed extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected(error: 'timed out');
}
