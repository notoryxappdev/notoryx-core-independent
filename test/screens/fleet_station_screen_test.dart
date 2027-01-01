// Fetching history from the person's own station, and where readings came
// from. The server is made up.
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/fleet_station.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/fleet_repeater_screen.dart';
import 'package:notoryx_core/screens/fleet_station_screen.dart';

import '../support/fake_fleet_radio.dart';

final class _Off extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final ridge = '01' * 32, barn = '03' * 32;
  final now = DateTime(2026, 12, 30, 12);
  late MeshDatabase db;
  late List<Uri> asked;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(WidgetTester tester, Widget home) async {
    db = MeshDatabase.inMemory();
    asked = [];
    final store = FleetStore(MeshStore(db));
    await tester.runAsync(() async {
      await store.add(ridge, name: 'Ridge Relay');
      await store.addPoint(ridge, (
        at: now.subtract(const Duration(hours: 5)),
        batteryMv: 3900,
        noiseFloor: -100,
      ), fleetSize: 1);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          safetyClockProvider.overrideWithValue(() => now),
          connectionProvider.overrideWith(_Off.new),
          fleetRadioProvider.overrideWith((ref) => null),
          fleetSecretsProvider.overrideWithValue(MemoryFleetSecrets()),
          stationClientProvider.overrideWithValue(
            () => MockClient((r) async {
              asked.add(r.url);
              return http.Response(
                jsonEncode(
                  r.url.path == '/api/fleet'
                      ? [
                          {'id': 1, 'public_key': ridge, 'name': 'Ridge'},
                          {'id': 3, 'public_key': barn, 'name': 'Barn'},
                        ]
                      : [
                          {
                            'polled_at':
                                now
                                    .subtract(const Duration(hours: 1))
                                    .millisecondsSinceEpoch ~/
                                1000,
                            'ok': 1,
                            'battery_mv': 4012,
                            'noise_floor': -112,
                            'last_snr': 7.5,
                            'firmware': 'v1.9.0',
                          },
                        ],
                ),
                200,
              );
            }),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settle(tester);
  }

  final address = find.byKey(const ValueKey('station-address'));
  final fetch = find.byKey(const ValueKey('station-fetch'));

  testWidgets('asks only when tapped, and offers the unknown ones', (
    tester,
  ) async {
    await open(tester, const FleetStationScreen());
    expect(asked, isEmpty);
    await tester.enterText(address, 'two words');
    await tap(tester, fetch);
    expect(find.textContaining('not an address'), findsOneWidget);
    expect(asked, isEmpty);

    await tester.enterText(address, '192.168.1.20');
    await tap(tester, fetch);
    expect(asked, hasLength(2));
    expect(find.text('Ridge Relay'), findsOneWidget);
    expect(find.text('New readings: 1'), findsOneWidget);
    await tap(
      tester,
      find.descendant(
        of: find.byKey(ValueKey('station-other-$barn')),
        matching: find.text('Add'),
      ),
    );
    expect(find.byKey(ValueKey('station-other-$barn')), findsNothing);
    // Not awaited: the page is still listening to the database.
    var keys = const <String>[];
    unawaited(
      FleetStore(MeshStore(db)).load().then((fleet) {
        keys = [for (final r in fleet) r.key];
      }),
    );
    await settle(tester);
    expect(keys, containsAll([ridge, barn]));
    await close(tester);
  });

  testWidgets('warns before http outside the own network', (tester) async {
    await open(tester, const FleetStationScreen());
    await tester.enterText(address, 'ops.example.org');
    await tap(tester, fetch);
    expect(find.text('Not encrypted'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(asked, isEmpty);
    await tap(tester, fetch);
    await tap(tester, find.byKey(const ValueKey('station-open-ok')));
    expect(asked, hasLength(2));
    await close(tester);
  });

  testWidgets('every reading says where it came from', (tester) async {
    await open(tester, FleetRepeaterScreen(repeaterKey: ridge));
    expect(find.textContaining('came from your station'), findsNothing);
    unawaited(
      StationStore(MeshStore(db)).add(
        ridge,
        (
          readings: [
            (
              at: now.subtract(const Duration(hours: 1)),
              batteryMv: 4012,
              noiseFloor: -112,
              rssi: null,
              snr: 7.5,
              upSeconds: null,
              neighbours: null,
            ),
          ],
          firmware: 'v1.9.0',
        ),
        station: 'station.local:8484',
        now: now,
      ),
    );
    await settle(tester);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('1 of the 2 readings here came from your station.'),
      200,
      scrollable: list,
    );
    await tester.pump();
    expect(find.textContaining('v1.9.0'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('fleet-readings')),
      200,
      scrollable: list,
    );
    await tester.pump();
    await tap(tester, find.byKey(const ValueKey('fleet-readings')));
    final rows = [
      for (final t in tester.widgetList<ListTile>(find.byType(ListTile)))
        (t.subtitle! as Text).data!,
    ];
    expect(rows, [
      '4.01 V · -112 dBm · SNR 7.5 dB\nFrom your station',
      '3.90 V · -100 dBm\nFrom your radio',
    ]);
    await close(tester);
  });
}
