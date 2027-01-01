import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/field_stats.dart' show statsFileSaverProvider;
import 'package:notoryx_core/app/packet_filter.dart';
import 'package:notoryx_core/app/packet_log.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/packet_log_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_share_sheet.dart';

/// A packet of [kind] on [route] through [path], with [rest] after it.
Uint8List _packet(
  PayloadKind kind, {
  RouteKind route = RouteKind.flood,
  List<int> path = const [],
  List<int> rest = const [1, 2, 3],
}) => Uint8List.fromList([
  kind.value << 2 | route.index,
  path.length,
  ...path,
  ...rest,
]);

void main() {
  test('every packet is in one group', () {
    PacketGroup of(List<int> raw) => PacketGroup.of((
      at: DateTime.utc(2026),
      snr: 1,
      rssi: -80,
      header: PacketHeader.parse(Uint8List.fromList(raw)),
      length: raw.length,
      raw: Uint8List.fromList(raw),
      radioKey: null,
    ));
    expect(
      {
        for (final kind in PayloadKind.values)
          if (kind != PayloadKind.unknown) kind: of(_packet(kind)),
      },
      {
        PayloadKind.request: PacketGroup.direct,
        PayloadKind.response: PacketGroup.direct,
        PayloadKind.text: PacketGroup.direct,
        PayloadKind.ack: PacketGroup.receipts,
        PayloadKind.advert: PacketGroup.adverts,
        PayloadKind.groupText: PacketGroup.channel,
        PayloadKind.groupData: PacketGroup.channel,
        PayloadKind.anonRequest: PacketGroup.direct,
        PayloadKind.path: PacketGroup.paths,
        PayloadKind.trace: PacketGroup.traces,
        PayloadKind.multipart: PacketGroup.other,
        PayloadKind.control: PacketGroup.control,
        PayloadKind.rawCustom: PacketGroup.other,
      },
    );
    expect(of([1]), PacketGroup.other);
  });

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(PacketLogScreen)));

  Future<(ConnectedApp, List<(String, String)>)> open(
    WidgetTester tester, {
    List<Override> more = const [],
  }) async {
    final saved = <(String, String)>[];
    final app = await ConnectedApp.open(
      tester,
      clock: () => DateTime.utc(2026, 12, 31, 9, 5),
      overrides: [
        ...more,
        statsFileSaverProvider.overrideWithValue((name, bytes) async {
          saved.add((name, utf8.decode(bytes)));
          return true;
        }),
      ],
      home: (_) => const PacketLogScreen(),
    );
    final log = container(tester).read(packetLogProvider.notifier);
    var minute = 0;
    for (final raw in [
      _packet(PayloadKind.ack),
      _packet(PayloadKind.trace),
      _packet(
        PayloadKind.groupText,
        path: [0xA7, 0xB8],
        rest: [0x11, 0xDE, 0xAD],
      ),
      _packet(
        PayloadKind.text,
        route: RouteKind.direct,
        path: [0xC9],
        rest: [0x22, 0xBE, 0xEF],
      ),
    ]) {
      log.add(
        RxLog(snr: -3.5, rssi: -101, packet: raw),
        at: DateTime.utc(2026, 12, 31, 8, minute++),
      );
    }
    await app.settle(2);
    return (app, saved);
  }

  testWidgets('chips narrow the list, and it says how much that is', (
    tester,
  ) async {
    final (app, _) = await open(tester);
    expect(find.text('4 shown of 4 heard'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('packets-channel')));
    expect(find.text('1 shown of 4 heard'), findsOneWidget);
    expect(find.textContaining('via A7 → B8'), findsOneWidget);
    expect(find.textContaining('C9'), findsNothing);
    await app.tap(find.byKey(const ValueKey('packets-direct')));
    expect(find.text('2 shown of 4 heard'), findsOneWidget);
    expect(
      find.textContaining('along a route, direct, next C9'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('a tap shows everything, with the bytes to copy', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final (app, _) = await open(tester);
    await app.tap(find.byKey(const ValueKey('packets-channel')));
    await app.tap(find.textContaining('via A7'));
    expect(find.text('Hops: 2'), findsOneWidget);
    expect(find.text('A7 → B8'), findsOneWidget);
    expect(find.text('1502A7B811DEAD'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('packet-copy')));
    expect(copied, ['1502A7B811DEAD']);
    await app.close();
  });

  testWidgets('a table of them is saved only after a warning', (tester) async {
    final (app, saved) = await open(tester);
    await app.tap(find.byKey(const ValueKey('packets-channel')));
    await app.tap(find.byKey(const ValueKey('packets-direct')));
    await app.tap(find.byTooltip('Save as CSV'));
    expect(find.textContaining('names, keys and places'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(saved, isEmpty);
    await app.tap(find.byTooltip('Save as CSV'));
    await app.tap(find.byKey(const ValueKey('packets-export-ok')));
    final (name, csv) = saved.single;
    expect(name, 'packets-2026-12-31T0905.csv');
    final lines = csv.trim().split('\r\n');
    expect(
      lines.first,
      'time_utc,type,route,hops,snr_db,rssi_dbm,length,hash,raw',
    );
    expect(lines, hasLength(3));
    expect(
      lines[1],
      allOf(
        startsWith(
          '2026-12-31T08:02:00.000Z,groupText,flood,a7>b8,-3.50,-101,7,',
        ),
        endsWith(',1502a7b811dead'),
      ),
    );
    expect(lines[2], contains(',text,direct,c9,'));
    await app.close();
  });

  testWidgets('the list can be shared, after the same warning', (tester) async {
    final cache = Directory.systemTemp.createTempSync('packet_share');
    addTearDown(() => cache.deleteSync(recursive: true));
    final sheet = FakeShareSheet();
    final (app, saved) = await open(tester, more: sheet.overrides(cache));
    await app.tap(find.byKey(const ValueKey('packets-share')));
    expect(sheet.files, isEmpty);
    await app.tap(find.byKey(const ValueKey('packets-export-ok')));
    for (var i = 0; i < 20 && sheet.files.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await app.settle();
    }
    expect(sheet.files.single.name, 'packets-2026-12-31T0905.csv');
    expect(utf8.decode(sheet.files.single.bytes), startsWith('time_utc,type,'));
    expect(saved, isEmpty);
    await app.close();
  });

  testWidgets('two thousand are kept, more are counted, and nothing shows '
      'behind the cover', (tester) async {
    final (app, _) = await open(tester);
    final log = container(tester).read(packetLogProvider.notifier);
    for (var i = 0; i < PacketLog.capacity; i++) {
      log.add(RxLog(snr: 1, rssi: -80, packet: _packet(PayloadKind.ack)));
    }
    await app.settle(2);
    expect(find.text('2000 shown of 2004 heard'), findsOneWidget);
    expect(find.textContaining('Only the last 2000'), findsOneWidget);
    container(tester).read(coverModeProvider.notifier).raise();
    await app.settle(2);
    expect(find.textContaining('shown of'), findsNothing);
    await app.close();
  });
}
