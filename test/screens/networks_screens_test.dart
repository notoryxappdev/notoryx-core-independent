import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/network_scan.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/saved_networks.dart';
import 'package:notoryx_core/app/wardrive_files.dart';
import 'package:notoryx_core/data/data.dart' show scanRestoreSetting;
import 'package:notoryx_core/presets/area_preset.dart';
import 'package:notoryx_core/presets/area_presets_provider.dart';
import 'package:notoryx_core/presets/community_presets.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/network_scan_screen.dart';
import 'package:notoryx_core/screens/network_sightings_screen.dart';
import 'package:notoryx_core/screens/saved_networks_screen.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/connected_app.dart';

final _now = DateTime.utc(2026, 12, 31, 12);

RadioSettings _on(double mhz) =>
    (frequencyMhz: mhz, bandwidthKhz: 62.5, spreadingFactor: 7, codingRate: 5);

Future<LatLng?> _here() async => const LatLng(35, -83);

class _NoAreas extends AreaPresetsController {
  @override
  Future<List<AreaPreset>> build() async => const [];
}

void main() {
  (String, String)? saved;

  Future<ConnectedApp> open(
    WidgetTester tester,
    Widget screen, {
    Future<void> Function(ConnectedApp app)? before,
  }) {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      home: (_) => screen,
      before: before,
      clock: () => _now,
      overrides: [
        mapTilesProvider.overrideWithValue(null),
        areaPresetsProvider.overrideWith(_NoAreas.new),
        communityPresetsProvider.overrideWith((ref) async => const []),
        allowedPhonePositionProvider.overrideWithValue(_here),
        scanTimingProvider.overrideWithValue((
          settle: const Duration(milliseconds: 5),
          answers: const Duration(milliseconds: 300),
          more: const Duration(milliseconds: 10),
          retry: const Duration(milliseconds: 5),
        )),
        wardriveFileSaverProvider.overrideWithValue((name, bytes) async {
          saved = (name, utf8.decode(bytes));
          return true;
        }),
      ],
    );
  }

  testWidgets('scan: pick networks, see who answered, join one', (
    tester,
  ) async {
    final app = await open(
      tester,
      const NetworkScanScreen(),
      before: (app) async {
        await saveNetwork(app.store, 'Valley', _on(912));
        await saveNetwork(app.store, 'Lake', _on(915));
        app.radio.nearRepeaters[0xAB] = (there: 5, here: 3, rssi: -95);
      },
    );
    await app.tap(find.text('Networks to try: 3 of 3'));
    expect(find.textContaining('In use now'), findsOneWidget);
    await app.tap(find.widgetWithText(CheckboxListTile, 'Lake'));
    expect(find.text('Networks to try: 2 of 3'), findsOneWidget);
    await app.tap(find.text('Start scan'));
    await app.settle(20);
    expect(app.radio.discoverPings, 2);
    expect(app.radio.frequencyKhz, 910525);
    expect(find.textContaining('ABABABAB'), findsNWidgets(2));

    await app.tap(find.widgetWithText(ListTile, 'Valley').first);
    expect(find.text('Switch to Valley?'), findsOneWidget);
    await app.tap(find.text('Join'));
    expect(app.radio.frequencyKhz, 912000);
    await app.close();
  });

  testWidgets('scan: says why it can’t, and what went wrong', (tester) async {
    final app = await open(tester, const NetworkScanScreen());
    await app.setConnected(false);
    expect(find.text('Connect your radio to scan.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Start scan'))
          .onPressed,
      isNull,
    );
    await app.close();
  });

  testWidgets('scan: under the cover no results show', (tester) async {
    final app = await open(
      tester,
      const NetworkScanScreen(),
      before: (app) async =>
          app.radio.nearRepeaters[0xAB] = (there: 5, here: 3, rssi: -95),
    );
    await app.tap(find.text('Start scan'));
    await app.settle(20);
    expect(find.textContaining('ABABABAB'), findsWidgets);
    final cover = ProviderScope.containerOf(
      tester.element(find.byType(NetworkScanScreen)),
    ).read(coverModeProvider.notifier);
    cover.raise();
    await app.settle();
    expect(find.textContaining('ABABABAB'), findsNothing);
    cover.drop();
    await app.settle();
    expect(find.textContaining('ABABABAB'), findsWidgets);
    await app.close();
  });

  testWidgets('messages waiting for a scan: a notice, and ways to end it', (
    tester,
  ) async {
    final app = await open(
      tester,
      const NetworkScanScreen(),
      before: (app) async {
        await app.store.saveSetting(
          scanRestoreSetting(app.radioKey),
          ScanRestore(settings: _on(912)).encode(),
        );
        app.sync.session.away = AwayReason.notBack;
      },
    );
    expect(find.byKey(const ValueKey('away-banner')), findsOneWidget);
    expect(find.textContaining('Messages wait until'), findsOneWidget);
    await app.tap(find.text('Put back now'));
    expect(app.radio.frequencyKhz, 912000);
    expect(find.byKey(const ValueKey('away-banner')), findsNothing);

    await app.run(
      () => app.store.saveSetting(
        scanRestoreSetting(app.radioKey),
        ScanRestore(settings: _on(915)).encode(),
      ),
    );
    app.sync.session.away = AwayReason.notBack;
    await app.settle();
    await app.tap(find.text('The settings are fine'));
    expect(app.radio.frequencyKhz, 912000);
    expect(app.sync.session.away, isNull);
    expect(find.byKey(const ValueKey('away-banner')), findsNothing);
    await app.close();
  });

  testWidgets('saved networks: joining one waits for a scan', (tester) async {
    final app = await open(
      tester,
      const SavedNetworksScreen(),
      before: (app) async {
        await saveNetwork(app.store, 'Valley', _on(912));
        app.sync.session.away = AwayReason.scanning;
      },
    );
    await app.tap(find.text('Join'));
    await app.tap(find.text('Join').last);
    expect(app.radio.frequencyKhz, 910525);
    expect(find.textContaining('A scan is running'), findsOneWidget);
    await app.close();
  });

  testWidgets('scan: thorough only listens', (tester) async {
    final app = await open(tester, const NetworkScanScreen());
    await app.tap(find.text('How to scan'));
    await app.tap(find.text('Thorough: only listen'));
    expect(find.textContaining('without sending anything'), findsOneWidget);
    await app.tap(find.text('Start scan'));
    expect(find.text('Cancel'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(find.text('Start scan'), findsOneWidget);
    expect(app.radio.discoverPings, 0);
    await app.close();
  });

  testWidgets('saved networks: add, refuse nonsense, join and remove', (
    tester,
  ) async {
    final app = await open(tester, const SavedNetworksScreen());
    expect(find.textContaining('Nothing is saved yet'), findsOneWidget);
    await app.tap(find.text('Add network'));
    expect(find.text('910.525'), findsOneWidget, reason: 'the radio’s own');
    await tester.enterText(
      find.byKey(const ValueKey('network-name')),
      'Valley',
    );
    await tester.enterText(find.byKey(const ValueKey('network-mhz')), '5');
    await app.tap(find.text('Save'));
    expect(find.textContaining('settings a radio can use'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('network-mhz')), '912,5');
    await app.tap(find.text('Save'));
    expect(find.text('Valley'), findsOneWidget);

    await app.tap(find.text('Join'));
    await app.tap(find.text('Cancel'));
    expect(app.radio.radioParamChanges, 0);
    await app.tap(find.text('Join'));
    await app.tap(find.text('Join').last);
    expect(app.radio.frequencyKhz, 912500);
    expect(find.textContaining('In use now'), findsOneWidget);
    expect(find.text('Join'), findsNothing);

    await app.tap(find.byTooltip('Remove network'));
    expect(find.text('Remove Valley?'), findsOneWidget);
    await app.tap(find.text('Delete'));
    expect(find.text('Valley'), findsNothing);
    expect(app.radio.frequencyKhz, 912500);
    await app.close();
  });

  testWidgets('networks heard: the newest, a map, export and clearing', (
    tester,
  ) async {
    final app = await open(
      tester,
      const NetworkSightingsScreen(),
      before: (app) async {
        for (var i = 0; i < listedSightings + 2; i++) {
          await addSighting(
            app.store,
            NetworkSighting(
              name: 'Net $i',
              settings: _on(912),
              at: _now.subtract(Duration(minutes: 100 - i)),
              packets: 4,
              latitude: i.isEven ? 35 + i / 1000 : null,
              longitude: i.isEven ? -83 : null,
            ),
          );
        }
      },
    );
    expect(find.text('Net 51'), findsOneWidget);
    expect(find.textContaining('The newest 50 of 52'), findsOneWidget);
    expect(find.byType(FlutterMap), findsOneWidget);
    await app.tap(find.byTooltip('Export the networks heard'));
    await app.tap(find.text('CSV'));
    expect(saved!.$1, 'network-sightings.csv');
    expect(const LineSplitter().convert(saved!.$2), hasLength(53));

    await app.tap(find.byTooltip('Clear the list'));
    await app.tap(find.text('Cancel'));
    expect(find.text('Net 51'), findsOneWidget);
    await app.tap(find.byTooltip('Clear the list'));
    await app.tap(find.text('Clear'));
    expect(find.textContaining('Nothing yet.'), findsOneWidget);
    expect(find.byType(FlutterMap), findsNothing);
    await app.close();
  });
}
