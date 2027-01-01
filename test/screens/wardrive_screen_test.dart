import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/wardrive.dart';
import 'package:notoryx_core/app/wardrive_files.dart';
import 'package:notoryx_core/data/data.dart' hide WardriveHit;
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/wardrive_guide_screen.dart';
import 'package:notoryx_core/screens/wardrive_noise.dart';
import 'package:notoryx_core/screens/wardrive_screen.dart';

import '../support/connected_app.dart';

final _ridge = 'ab12cd34'.padRight(64, '0');
final _now = DateTime.utc(2026, 12, 31, 12);

/// A finished drive with a point of each kind.
Future<int> _drive(
  ConnectedApp app, {
  String name = 'Ridge loop',
  int minutes = 60,
}) {
  final start = _now.subtract(Duration(minutes: minutes));
  final at = start.millisecondsSinceEpoch;
  WardriveRecord point(int i, WardriveKind kind, List<WardriveReply> replies) =>
      WardriveRecord(
        kind: kind,
        at: at + i * 1000,
        latitude: 35 + i / 100,
        longitude: -83,
        noise: -105,
        replies: replies,
      );
  return saveImportedDrive(
    app.db,
    name: name,
    fileId: name,
    startedAt: at,
    endedAt: at + 60000,
    records: [
      point(0, WardriveKind.discovery, [
        WardriveReply(repeater: _ridge, there: 6, here: 3, rssi: -90),
      ]),
      point(1, WardriveKind.discovery, const []),
      point(2, WardriveKind.skipped, const []),
    ],
    noise: [(at: at, dbm: -112), (at: at + 3000, dbm: -88)],
  );
}

void main() {
  late StreamController<WardriveFix> gps;
  (String, Uint8List)? saved;
  Uint8List? picked;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Future<void> Function(ConnectedApp app)? before,
    WardriveSettings settings = const WardriveSettings(),
    bool embedded = false,
    Locale region = const Locale('de', 'DE'),
  }) async {
    gps = StreamController.broadcast();
    saved = null;
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      home: (_) => embedded
          ? const Scaffold(body: WardriveScreen(embedded: true))
          : const WardriveScreen(),
      prepare: (radio) => radio
        ..channels[2] = (wardriveChannelName, List.filled(16, 0x22))
        ..nearRepeaters[0xAB] = (there: 5, here: 3, rssi: -95),
      before: (app) async {
        await app.store.saveSetting(WardriveSettings.key, settings.encode());
        await before?.call(app);
      },
      clock: () => _now,
      region: region,
      overrides: [
        mapTilesProvider.overrideWithValue(null),
        wardriveScreenOffProvider.overrideWithValue(true),
        wardriveFixesProvider.overrideWithValue(
          ({required ask, required screenOff}) => gps.stream,
        ),
        wardriveListenProvider.overrideWithValue(
          const Duration(milliseconds: 60),
        ),
        wardriveFileSaverProvider.overrideWithValue((name, bytes) async {
          saved = (name, bytes);
          return true;
        }),
        wardriveFilePickerProvider.overrideWithValue(() async => picked),
      ],
    );
  }

  testWidgets('under the cover a full list says nothing', (tester) async {
    final app = await open(
      tester,
      before: (app) async {
        for (var i = 0; i < maxDrives; i++) {
          await app.db
              .into(app.db.wardrives)
              .insert(WardrivesCompanion.insert(name: 'd$i', startedAt: i));
        }
      },
    );
    ProviderScope.containerOf(tester.element(find.byType(WardriveScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    await app.tap(find.text('Start'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Waiting for the phone’s position…'), findsOneWidget);
    await app.tap(find.text('Stop'));
    expect(find.text('Start'), findsOneWidget);
    final left = await app.run(() => app.db.select(app.db.wardrives).get());
    expect(left, hasLength(maxDrives));
    await app.close();
  });

  testWidgets('start, ping by hand and stop', (tester) async {
    final app = await open(tester);
    expect(find.text('No drives yet.'), findsWidgets);
    await app.tap(find.text('Start'));
    expect(find.text('Waiting for the phone’s position…'), findsOneWidget);
    expect(app.radio.discoverPings, 0);
    gps.add((latitude: 35, longitude: -83, accuracy: 5, at: _now, speed: 9));
    await app.settle();
    expect(app.radio.discoverPings, 1);
    expect(find.text('1 repeater answered.'), findsOneWidget);
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.byTooltip('Follow my position'), findsOneWidget);
    expect(find.text('Mode'), findsNothing, reason: 'fixed during a drive');
    await app.tap(find.text('Ping now'));
    expect(app.radio.discoverPings, 2);
    await app.tap(find.text('Stop'));
    expect(find.text('Start'), findsOneWidget);
    expect(find.byTooltip('Delete drive'), findsOneWidget);
    await app.close();
  });

  testWidgets('channel mode explains itself before the first post', (
    tester,
  ) async {
    final app = await open(
      tester,
      settings: const WardriveSettings(mode: WardriveMode.channel),
    );
    await app.tap(find.text('Start'));
    expect(find.text('Post in #wardriving?'), findsOneWidget);
    expect(
      find.textContaining('posts “wardrive ping” in #wardriving again'),
      findsOneWidget,
    );
    await app.tap(find.text('Cancel'));
    expect(find.text('Stop'), findsNothing);

    await app.tap(find.text('Start'));
    await app.tap(find.text('Post there'));
    expect(find.text('Stop'), findsOneWidget);
    await app.tap(find.text('Stop'));
    await app.tap(find.text('Start'));
    expect(find.text('Stop'), findsOneWidget, reason: 'asked only once');
    await app.tap(find.text('Stop'));
    expect(app.radio.sentTexts, isEmpty, reason: 'no position yet');
    await app.close();
  });

  testWidgets('the choices are kept', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('Mode'));
    await app.tap(find.textContaining('Channel: post').last);
    expect(find.text('Channel for pings'), findsOneWidget);
    await app.tap(find.text('Channel for pings'));
    expect(find.text('Public'), findsNothing);
    await app.tap(find.text('#trail').last);
    await app.tap(find.text('More options'));
    await app.tap(find.text('Go on with the screen off'));
    final kept = await app.run(
      () async => WardriveSettings.decode(
        await app.store.setting(WardriveSettings.key),
      ),
    );
    expect(kept.mode, WardriveMode.channel);
    expect(kept.channel, '#trail');
    expect(kept.screenOff, isTrue);
    await app.close();
  });

  testWidgets('a saved drive: legend, square, noise and statistics', (
    tester,
  ) async {
    final app = await open(tester, before: _drive);
    for (final label in [
      'Both ways',
      'A repeater heard you',
      'You heard a repeater',
      'No answer',
      'Not tried',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('From a file'), findsOneWidget);
    expect(
      find.text('Lowest -112, highest -88, average -100 dBm'),
      findsOneWidget,
    );
    await app.tap(find.text('How each repeater did'));
    expect(find.text('AB12CD34'), findsOneWidget);
    expect(find.text('Squares: 1 · Best 3.0 dB, average 3.0 dB'), findsOne);

    // The square in the middle of the map is the one without an answer.
    await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
    await app.settle();
    expect(find.textContaining('No answer: 1'), findsOneWidget);
    expect(find.textContaining('Last: 59 min ago'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await app.settle();

    await app.tap(find.text('300 m'));
    expect(find.text('100 m'), findsOneWidget);
    await app.tap(find.text('All repeaters'));
    await app.tap(find.text('AB12CD34').last);
    expect(find.text('Both ways'), findsNothing, reason: 'signal colours now');
    await app.close();
  });

  testWidgets('the square size follows the distance unit', (tester) async {
    final app = await open(
      tester,
      before: _drive,
      region: const Locale('en', 'US'),
    );
    await app.tap(find.text('980 ft'));
    expect(find.text('330 ft'), findsOneWidget);
    await app.close();
  });

  testWidgets('the noise graph tells about a ping', (tester) async {
    final app = await open(tester, before: _drive);
    final graph = find.descendant(
      of: find.byType(WardriveNoiseCard),
      matching: find.byType(LayoutBuilder),
    );
    await tester.tapAt(tester.getTopLeft(graph) + const Offset(4, 20));
    await app.settle();
    expect(
      find.textContaining(RegExp('1 repeater answered. .*105')),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('export, delete with a question, and import again', (
    tester,
  ) async {
    final app = await open(tester, before: _drive);
    await app.tap(find.byTooltip('Export this drive'));
    await app.tap(find.textContaining('GeoJSON'));
    expect(saved!.$1, 'notoryx-wardrive-20261231T110000Z.geojson');
    expect(
      jsonDecode(utf8.decode(saved!.$2)),
      containsPair('id', 'Ridge loop'),
    );

    await app.tap(find.byTooltip('Delete drive'));
    expect(find.text('Delete Ridge loop?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(find.text('Ridge loop'), findsOneWidget);
    await app.tap(find.byTooltip('Delete drive'));
    await app.tap(find.text('Delete'));
    expect(find.text('Ridge loop'), findsNothing);
    expect(find.byType(FlutterMap), findsNothing);

    picked = saved!.$2;
    await app.tap(find.text('Import'));
    expect(find.text('Drive imported. Points: 3.'), findsOneWidget);
    expect(find.text('Ridge loop'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await app.settle();
    picked = utf8.encode('junk');
    await app.tap(find.text('Import'));
    expect(
      find.text('This file is not a drive exported from this app.'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('a full list asks before deleting', (tester) async {
    final app = await open(
      tester,
      before: (app) async {
        for (var i = 0; i < maxDrives; i++) {
          await app.db
              .into(app.db.wardrives)
              .insert(
                WardrivesCompanion.insert(name: 'Drive $i', startedAt: i),
              );
        }
      },
    );
    await app.tap(find.text('Start'));
    await app.settle(30);
    expect(find.text('Delete the oldest drive?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(find.text('Drive 0'), findsOneWidget);
    await app.tap(find.text('Start'));
    await app.settle(30);
    await app.tap(find.text('Delete'));
    await app.settle(30);
    expect(find.text('Drive 0'), findsNothing);
    await app.tap(find.text('Stop'));
    await app.close();
  });

  testWidgets('embedded, it has no bar of its own', (tester) async {
    final app = await open(tester, embedded: true);
    expect(find.byType(AppBar), findsNothing);
    await app.tap(find.byTooltip('Wardrive guide'));
    expect(find.byType(WardriveGuideScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('the guide has seven parts, also with large text', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const WardriveGuideScreen(),
      textScale: 2,
    );
    expect(find.textContaining('Connect your radio'), findsOneWidget);
    var parts = 0;
    for (final title in [
      'Starting',
      'The four modes',
      'Colours',
      'Sharing the air',
      'Antennas and repeaters in the car',
      'Screen off and battery',
      'Sharing a drive',
    ]) {
      await app.scrollTo(find.text(title));
      parts++;
    }
    expect(parts, 7);
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
