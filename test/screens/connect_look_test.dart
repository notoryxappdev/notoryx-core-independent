// The connection page: what the large card says, the radios found, what to
// try when there are none, and the other ways as tiles.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart' show RadioLink;
import 'package:notoryx_core/screens/connect_parts.dart';
import 'package:notoryx_core/screens/connect_screen.dart';

class _Radios implements RadioConnector {
  final found = StreamController<BleTarget>();
  final opened = <RadioTarget>[];

  @override
  bool get supportsUsb => true;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => found.stream;

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) => throw UnimplementedError();
}

class _Idle extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  Finder key(String name) => find.byKey(ValueKey(name));

  Future<_Radios> open(
    WidgetTester tester, {
    bool still = false,
    bool wifi = false,
    double textScale = 1,
    Size size = const Size(390, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final radios = _Radios();
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_Idle.new),
          radioConnectorProvider.overrideWithValue(radios),
          savedRadiosProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: still,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: ConnectScreen(wifi: wifi),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return radios;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  bool moves(WidgetTester tester) {
    final paint = tester.widget<CustomPaint>(key('connect-radar'));
    return (paint.painter! as RadarPainter).spread.isAnimating;
  }

  testWidgets('searches, names the signal in words, and offers a stop', (
    tester,
  ) async {
    final radios = await open(tester);
    expect(find.text('Looking for radios…'), findsOneWidget);
    expect(moves(tester), isTrue);
    radios.found
      ..add(const BleTarget(deviceId: 'a', label: 'Near', rssi: -55))
      ..add(const BleTarget(deviceId: 'b', label: 'Far', rssi: -97));
    await tester.pump();
    await tester.pump();
    expect(find.text('Radios found: 2'), findsOneWidget);
    expect(find.text('Strong'), findsOneWidget);
    expect(find.text('Weak'), findsOneWidget);
    expect(find.textContaining('dBm'), findsNothing);

    await tester.tap(key('connect-stop-search'));
    await tester.pump();
    expect(moves(tester), isFalse);
    expect(key('connect-search'), findsOneWidget);
    await close(tester);
  });

  testWidgets('nothing moves for someone who asked for less motion', (
    tester,
  ) async {
    await open(tester, still: true);
    expect(find.text('Looking for radios…'), findsOneWidget);
    expect(moves(tester), isFalse);
    await close(tester);
  });

  testWidgets('with none found there are tips and the checks', (tester) async {
    final radios = await open(tester);
    expect(key('connect-trouble'), findsNothing);
    unawaited(radios.found.close());
    await tester.pump();
    await tester.pump();
    expect(find.text('No radios found'), findsOneWidget);
    expect(find.textContaining('a few steps'), findsOneWidget);
    expect(key('connect-trouble'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a failed search keeps its place for Bluetooth', (tester) async {
    final radios = await open(tester);
    radios.found.addError('adapter off');
    await tester.pump();
    await tester.pump();
    expect(key('connect-bluetooth-trouble'), findsOneWidget);
    // What the system said is a tap away, not on the page itself.
    expect(find.textContaining('Bluetooth isn’t ready yet'), findsOneWidget);
    expect(find.textContaining('adapter off'), findsNothing);
    await tester.tap(key('error-details'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('adapter off'), findsOneWidget);
    await close(tester);
  });

  testWidgets('USB and Wi-Fi unfold from their tiles', (tester) async {
    await open(tester);
    expect(key('wifi-address'), findsNothing);
    await tester.tap(key('connect-way-wifi'));
    await tester.pump();
    expect(key('wifi-address'), findsOneWidget);
    await tester.tap(key('connect-way-usb'));
    await tester.pump();
    expect(key('wifi-address'), findsNothing);
    expect(find.text('No USB devices'), findsOneWidget);
    await close(tester);
    await open(tester, wifi: true);
    expect(key('wifi-address'), findsOneWidget);
    await close(tester);
  });

  testWidgets('is at most 720 wide on a large screen', (tester) async {
    await open(tester, size: const Size(1400, 1600));
    expect(tester.getSize(find.byType(ListView)).width, 720);
    expect(tester.getCenter(find.byType(ListView)).dx, 700);
    await close(tester);
  });

  for (final size in const [Size(360, 640), Size(720, 340)]) {
    testWidgets('fits $size with text twice as large', (tester) async {
      final radios = await open(tester, size: size, textScale: 2, wifi: true);
      radios.found.add(
        const BleTarget(deviceId: 'a', label: 'A radio nearby', rssi: -80),
      );
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -250));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  }

  test('signal words follow the strength', () {
    expect(NearbySignal.of(-60), NearbySignal.strong);
    expect(NearbySignal.of(-80), NearbySignal.usable);
    expect(NearbySignal.of(-95), NearbySignal.weak);
  });
}
