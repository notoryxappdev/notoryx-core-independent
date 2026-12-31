// The field statistics and signal statistics pages.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/field_stats.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/field_stats_screen.dart';
import 'package:notoryx_core/screens/signal_stats_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  final saved = <(String, String)>[];
  setUp(saved.clear);
  Future<bool> save(String name, Uint8List bytes) async {
    saved.add((name, utf8.decode(bytes)));
    return true;
  }

  final now = DateTime(2026, 12, 29, 12);

  Future<ConnectedApp> field(WidgetTester tester, {bool covered = false}) =>
      ConnectedApp.open(
        tester,
        home: (_) => const FieldStatsScreen(),
        clock: () => now,
        prepare: (radio) => radio.contacts.add(
          contactFrame(
            '=Ridge Relay',
            keyByte: 0xA1,
            type: NodeType.repeater,
            latitude: 46.1,
            longitude: 7,
          ),
        ),
        before: (app) async {
          Future<void> heard(int key, int type, Duration ago, String name) =>
              recordSighting(
                app.db,
                app.radioKey,
                nodeKey: toHex(List.filled(32, key)),
                at: now.subtract(ago),
                name: name,
                type: type,
                snr: 7.5,
                hops: 0,
              );
          await heard(0xA1, 2, const Duration(minutes: 3), '=Ridge Relay');
          await heard(0xC4, 99, const Duration(hours: 3), 'Odd one');
          await heard(0xD5, 1, const Duration(days: 9), 'Sam');
        },
        overrides: [
          allowedPhonePositionProvider.overrideWithValue(
            () async => const LatLng(46, 7),
          ),
          statsFileSaverProvider.overrideWithValue(save),
          if (covered) coverModeProvider.overrideWithBuild((_, _) => true),
        ],
      );

  String count(WidgetTester tester, String id) => tester
      .widget<Text>(
        find
            .descendant(
              of: find.byKey(ValueKey('count-$id')),
              matching: find.byType(Text),
            )
            .last,
      )
      .data!;

  testWidgets('counts every remembered node, not only contacts', (
    tester,
  ) async {
    final app = await field(tester);
    // Alice and the relay are contacts; the other two only in the journal.
    expect(find.textContaining('remembers for this radio: 4'), findsOneWidget);
    await app.scrollTo(find.byKey(const ValueKey('count-unknown')));
    expect(count(tester, 'quarter'), '1');
    expect(count(tester, 'day'), '1');
    expect(count(tester, 'older'), '1');

    await app.scrollTo(find.text('When each node was last heard'));
    await app.scrollTo(find.textContaining('isn’t how much traffic'));
    expect(find.byKey(const ValueKey('field-bars')), findsOneWidget);

    await app.scrollTo(find.byKey(const ValueKey('count-kind-unknown')));
    expect(find.text('Unknown kind'), findsOneWidget);
    expect(count(tester, 'kind-unknown'), '1');
    await app.scrollTo(find.byKey(const ValueKey('count-reach-direct')));
    await app.close();
  });

  testWidgets('nearest nodes, the best repeaters, and a list behind a number', (
    tester,
  ) async {
    final app = await field(tester);
    await app.tap(find.byKey(const ValueKey('count-quarter')));
    expect(find.byType(StatNodesScreen), findsOneWidget);
    expect(find.text('=Ridge Relay'), findsOneWidget);
    expect(find.text('Odd one'), findsNothing);
    await tester.pageBack();
    await app.settle();
    final key = 'a1' * 32;
    await app.scrollTo(find.byKey(ValueKey('placed-$key')));
    expect(
      find.descendant(
        of: find.byKey(ValueKey('placed-$key')),
        matching: find.textContaining(RegExp(r'(11\.1 km|6\.9 mi) N$')),
      ),
      findsOneWidget,
    );
    await app.scrollTo(find.byKey(ValueKey('direct-$key')));
    await app.scrollTo(find.text('Nothing stands out.'));
    await app.close();
  });

  testWidgets('the file has the chosen time only, safe for a spreadsheet', (
    tester,
  ) async {
    final app = await field(tester);
    await app.tap(find.byKey(const ValueKey('field-export')));
    final (name, csv) = saved.single;
    expect(name, 'field-statistics.csv');
    expect(csv, contains('Odd one'));
    expect(csv, isNot(contains('Sam')));
    expect(csv, isNot(contains('\n=')));
    expect(find.text('File saved'), findsOneWidget);
    await app.close();
  });

  testWidgets('field statistics show nothing under the cover', (tester) async {
    final app = await field(tester, covered: true);
    expect(find.byKey(const ValueKey('field-list')), findsNothing);
    expect(find.textContaining('Ridge'), findsNothing);
    await app.close();
  });

  Future<void> hear(ConnectedApp app, int rssi, int quarters) async {
    app.radio.link.emit([PushCode.rxLog, quarters & 0xFF, rssi & 0xFF, 1, 2]);
    await app.settle(2);
  }

  testWidgets('signal statistics count, export and start again', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const SignalStatsScreen(),
      clock: () => now,
      overrides: [statsFileSaverProvider.overrideWithValue(save)],
    );
    expect(find.byKey(const ValueKey('signal-nothing')), findsOneWidget);
    await hear(app, -90, 20);
    await hear(app, -100, 28);
    await app.settle(12);
    expect(find.text('Packets heard: 2'), findsOneWidget);
    Finder inCard(String card, String text) => find.descendant(
      of: find.byKey(ValueKey('signal-$card')),
      matching: find.text(text),
    );
    expect(inCard('rssi', '-95 dBm'), findsOneWidget);
    expect(inCard('rssi', '5.0 dB'), findsOneWidget);
    expect(inCard('snr', '6.0 dB'), findsOneWidget);
    expect(inCard('snr', '1.0 dB'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('signal-export')));
    expect(saved.single.$2, contains(',2,-100.0,-95.0,-90.0,5.0,'));
    await app.tap(find.byKey(const ValueKey('signal-clear')));
    expect(find.byKey(const ValueKey('signal-nothing')), findsOneWidget);
    await app.close();
  });

  testWidgets('signal statistics show nothing under the cover', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const SignalStatsScreen(),
      overrides: [coverModeProvider.overrideWithBuild((_, _) => true)],
    );
    await hear(app, -90, 20);
    await app.settle(12);
    expect(find.byKey(const ValueKey('signal-nothing')), findsOneWidget);
    await app.close();
  });
}
