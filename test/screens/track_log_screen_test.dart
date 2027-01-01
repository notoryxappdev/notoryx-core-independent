// The track page: where the places come from, and how a track goes out.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/track_log.dart';
import 'package:notoryx_core/app/track_source.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/manage_actions.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/track_log_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_share_sheet.dart';

List<int> _i24(int v) => [v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF];

/// A radio's own reading with a place in it.
List<int> _gps(double lat, double lon, double alt) => [
  1,
  136,
  ..._i24((lat * 10000).round()),
  ..._i24((lon * 10000).round()),
  ..._i24((alt * 100).round()),
];

void main() {
  group('from the radio', () {
    Future<ConnectedApp> open(WidgetTester tester, {String? gps = '1'}) =>
        ConnectedApp.open(
          tester,
          prepare: (radio) {
            if (gps != null) radio.customSettings['gps'] = gps;
            radio.selfTelemetry = _gps(46.5, 8.25, 1820);
          },
          overrides: [
            trackFixesProvider.overrideWithValue(
              () => throw StateError('the phone must not be asked'),
            ),
          ],
          home: (_) => const TrackLogScreen(),
        );

    Future<void> start(WidgetTester tester, ConnectedApp app) async {
      await app.tap(find.text('The radio'));
      expect(find.textContaining('once a minute'), findsOneWidget);
      await app.tap(find.text('Start recording'));
      await app.settle();
    }

    Future<List<TrackPoint>> points(ConnectedApp app) => app.run(() async {
      final track = (await app.store.watchTracks().first).single;
      return app.store.watchTrackPoints(track.id).first;
    });

    testWidgets('asks every minute and keeps only real moves', (tester) async {
      final app = await open(tester);
      await start(tester, app);
      expect(find.text('Stop recording'), findsOneWidget);
      expect((await points(app)).single.altitude, 1820);

      // Still there: nothing new.
      await tester.pump(trackRadioEvery);
      await app.settle();
      expect(await points(app), hasLength(1));

      app.radio.selfTelemetry = _gps(46.51, 8.25, 1850);
      await tester.pump(trackRadioEvery);
      await app.settle();
      expect((await points(app)).last.latitude, closeTo(46.51, 1e-6));

      // Nothing is asked under the cover.
      final cover = ProviderScope.containerOf(
        tester.element(find.byType(TrackLogScreen)),
      ).read(coverModeProvider.notifier)..raise();
      app.radio.selfTelemetry = _gps(46.52, 8.25, 1850);
      await tester.pump(trackRadioEvery);
      await app.settle();
      expect(await points(app), hasLength(2));
      cover.drop();
      await app.settle();

      await app.tap(find.text('Stop recording'));
      app.radio.selfTelemetry = _gps(46.53, 8.25, 1850);
      await tester.pump(trackRadioEvery);
      await app.settle();
      expect(await points(app), hasLength(2));
      await app.close();
    });

    testWidgets('GPS off on the way: paused, and no stored position', (
      tester,
    ) async {
      final app = await open(tester);
      await start(tester, app);
      expect(find.byKey(const ValueKey('track-paused')), findsNothing);
      expect(find.text('Recording'), findsOneWidget);
      app.radio
        ..customSettings['gps'] = '0'
        ..selfTelemetry = _gps(40, 9, 10);
      await tester.pump(trackRadioEvery);
      await app.settle();
      expect(await points(app), hasLength(1));
      expect(
        find.text('Paused until the radio’s GPS is on again.'),
        findsNWidgets(2),
      );
      expect(find.text('Recording'), findsNothing);

      app.radio
        ..customSettings['gps'] = '1'
        ..selfTelemetry = _gps(46.51, 8.25, 1850);
      await tester.pump(trackRadioEvery);
      await app.settle();
      expect(await points(app), hasLength(2));
      expect(find.byKey(const ValueKey('track-paused')), findsNothing);
      await app.tap(find.text('Stop recording'));
      await app.close();
    });

    testWidgets('a lost radio shows as paused until it is back', (
      tester,
    ) async {
      final app = await open(tester);
      await start(tester, app);
      await app.setConnected(false);
      expect(
        find.text('Paused until this radio is connected again.'),
        findsNWidgets(2),
      );
      expect(find.text('Stop recording'), findsOneWidget);
      await app.setConnected(true);
      expect(find.byKey(const ValueKey('track-paused')), findsNothing);
      await app.setConnected(false);
      await app.tap(find.text('Stop recording'));
      expect(find.byKey(const ValueKey('track-paused')), findsNothing);
      await app.close();
    });

    for (final gps in [null, '0']) {
      testWidgets('a radio with GPS "$gps" says so, without a track', (
        tester,
      ) async {
        final app = await open(tester, gps: gps);
        await start(tester, app);
        expect(
          find.text('This radio has no GPS, or it is switched off.'),
          findsOneWidget,
        );
        expect(await app.run(() => app.store.watchTracks().first), isEmpty);
        await app.close();
      });
    }

    testWidgets('the choice is kept', (tester) async {
      final app = await open(tester);
      await app.tap(find.text('The radio'));
      await app.settle();
      expect(
        await app.run(() => app.store.setting(trackSourceSetting)),
        'radio',
      );
      await app.close();
    });
  });

  group('a track goes out', () {
    late Directory cache;
    late FakeShareSheet sheet;
    late List<String> saved;

    setUp(() {
      cache = Directory.systemTemp.createTempSync('track_share');
      sheet = FakeShareSheet();
      saved = [];
      addTearDown(() => cache.deleteSync(recursive: true));
    });

    Future<ConnectedApp> open(WidgetTester tester) {
      late Track track;
      return ConnectedApp.open(
        tester,
        before: (app) async {
          final id = await app.store.startTrack('Walk');
          for (var i = 0; i < 3; i++) {
            await app.store.addTrackPoint(
              id,
              latitude: 46.50312 + i / 100,
              longitude: 8.25377,
              altitude: 500,
            );
          }
          await app.store.endOpenTracks();
          track = (await app.store.watchTracks().first).single;
        },
        overrides: [
          ...sheet.overrides(cache),
          mapTilesProvider.overrideWithValue(null),
          trackFileSaverProvider.overrideWithValue((
            String name,
            Uint8List bytes,
          ) async {
            saved.add(utf8.decode(bytes));
            return true;
          }),
        ],
        home: (_) =>
            Builder(builder: (context) => TrackDetailScreen(track: track)),
      );
    }

    testWidgets('saved exactly, or rounded', (tester) async {
      final app = await open(tester);
      await app.tap(find.byTooltip('Save as GPX'));
      await app.tap(find.byKey(const ValueKey('track-exact')));
      await app.settle();
      expect(saved.single, contains('46.50312'));
      await app.tap(find.byTooltip('Save as GPX'));
      expect(find.text('Rounded to about 100 m'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('track-rounded')));
      await app.settle();
      expect(saved.last, isNot(contains('46.50312')));
      expect('<trkpt'.allMatches(saved.last), hasLength(3));
      await app.close();
    });

    testWidgets('shared, and only after the choice', (tester) async {
      final app = await open(tester);
      await app.tap(find.byKey(const ValueKey('track-share')));
      expect(sheet.files, isEmpty);
      await app.tap(find.byKey(const ValueKey('track-rounded')));
      await app.settle(25);
      expect(sheet.files.single.name, 'Walk.gpx');
      expect(
        utf8.decode(sheet.files.single.bytes),
        isNot(contains('46.50312')),
      );
      expect(saved, isEmpty);
      await app.close();
    });
  });

  testWidgets('your own signed card, as a link to copy or share', (
    tester,
  ) async {
    final cache = Directory.systemTemp.createTempSync('card_share');
    addTearDown(() => cache.deleteSync(recursive: true));
    final sheet = FakeShareSheet();
    final app = await ConnectedApp.open(
      tester,
      overrides: sheet.overrides(cache),
      home: (app) => Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => showContactsMenu(
              context,
              ref,
              radioName: 'Base',
              radioKey: app.radioKey,
            ),
            child: const Text('menu'),
          ),
        ),
      ),
    );
    await app.tap(find.text('menu'));
    await app.tap(find.text('Your signed contact card'));
    await app.settle();
    expect(find.textContaining('name and key'), findsOneWidget);
    final share = find.byKey(const ValueKey('link-share'));
    await tester.ensureVisible(share);
    await app.tap(share);
    expect(sheet.texts.single, startsWith('meshcore://'));
    await app.close();
  });
}
