import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/coverage_capture.dart';
import 'package:notoryx_core/app/coverage_sharing.dart' show coverageProbeEvery;

import '../support/connected_app.dart';
import '../support/coverage_rig.dart';

CaptureObservation _seen(
  String key, {
  String name = 'Ridge Relay',
  double snr = 5,
  double? lat = 46.5,
  double? lon = 8.25,
}) => CaptureObservation(
  at: DateTime.utc(2026, 12, 30, 12),
  nodeKey: key,
  nodeName: name,
  nodeType: 'repeater',
  pathLength: 0,
  pathHex: '',
  recorderLatitude: lat,
  recorderLongitude: lon,
  positionSource: lat == null ? null : capturePhone,
  rssi: -90,
  snr: snr,
  frequencyKhz: 910525,
  bandwidthHz: 62500,
  transport: 'bluetooth',
);

void main() {
  final session = CaptureSession(
    id: 'x',
    startedAt: DateTime.utc(2026, 12, 30, 9, 5, 7),
    endedAt: DateTime.utc(2026, 12, 30, 9, 45),
    count: 1,
    nodes: 1,
  );

  group('files', () {
    test('the CSV names its units and has every column', () {
      final lines = captureCsv([_seen('ab')]).split('\r\n');
      expect(lines.first, captureColumns.join(','));
      expect(lines.first, contains('frequency_khz'));
      expect(lines.first, contains('bandwidth_hz'));
      expect(
        lines[1],
        '2026-12-30T12:00:00.000Z,ab,Ridge Relay,repeater,0,,,,46.5,8.25,'
        '-90,5.0,,,910525,62500,,,bluetooth,phone',
      );
      expect(_seen('ab').toJson().keys, captureColumns);
    });

    test('names can’t run as formulas, and quotes and commas survive', () {
      String name(String n) =>
          captureCsv([_seen('ab', name: n)]).split('ab,')[1].split(',repe')[0];
      expect(name('=1+1'), "'=1+1");
      expect(name('+1'), "'+1");
      expect(name('-1'), "'-1");
      expect(name('@x'), "'@x");
      expect(name('  =1'), "'  =1");
      expect(name('＝1'), "'＝1");
      expect(name('a "b", c'), '"a ""b"", c"');
      expect(name('=a,"b"'), '"\'=a,""b"""');
      expect(name('Hut 2-3'), 'Hut 2-3');
    });

    test('the JSON says what the signal columns are', () {
      final j = jsonDecode(captureJson(session, [_seen('ab')])) as Map;
      expect(j['signal_note'], captureSignalNote);
      expect(j['started_at'], '2026-12-30T09:05:07.000Z');
      expect((j['observations'] as List).single, _seen('ab').toJson());
    });

    test('file names start with the app’s name', () {
      expect(
        captureFileName(session, 'csv'),
        'notoryx-coverage-2026-12-30T09-05-07.csv',
      );
    });
  });

  test('saved sessions are read back, damaged ones left out', () {
    final raw = jsonEncode([
      session.toJson(),
      5,
      {'id': 1},
    ]);
    expect(readCaptureIndex(raw).single.toJson(), session.toJson());
    expect(readCaptureIndex('nonsense'), isEmpty);
    final data = jsonEncode([
      _seen('ab').toJson(),
      {'node_key': 'x'},
    ]);
    expect(readCaptureData(data).single.toJson(), _seen('ab').toJson());
    expect(readCaptureData('{}'), isEmpty);
  });

  test('comparing goes by key and takes the best SNR', () {
    final result = compareCaptures(
      [_seen('a', snr: 1), _seen('a', snr: 6), _seen('b')],
      [
        _seen('a', snr: -4, name: 'New name', lat: 46.6),
        _seen('c', name: '', lat: null, lon: null),
      ],
    );
    expect((result.nodesA, result.nodesB), (2, 2));
    expect(result.both, [(key: 'a', name: 'New name', a: 6.0, b: -4.0)]);
    expect(result.onlyA.single.key, 'b');
    expect(result.onlyB.single.key, 'c');
    expect(result.apart, closeTo(11100, 100));
    expect(compareCaptures([], [_seen('a')]).apart, isNull);
  });

  group('recording', () {
    late CoverageRig rig;

    Future<(ConnectedApp, ProviderContainer)> open(
      WidgetTester tester, {
      Future<void> Function(ConnectedApp app)? before,
      (double, double)? radioAt,
    }) async {
      rig = CoverageRig();
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const Placeholder(),
        clock: () => rig.now,
        before: before,
        prepare: (radio) => radio
          ..latitude = radioAt?.$1
          ..longitude = radioAt?.$2,
        overrides: rig.overrides,
      );
      final c = containerOf(tester, Placeholder);
      c.listen(coverageCaptureProvider, (_, _) {});
      c.listen(captureHistoryProvider, (_, _) {});
      await app.settle();
      return (app, c);
    }

    testWidgets('notes each advert once, with place and signal', (
      tester,
    ) async {
      final (app, c) = await open(tester);
      final capture = c.read(coverageCaptureProvider.notifier);
      expect(await app.act(capture.start), isNull);
      rig.fixes.add(rig.fix(46.503, 8.253));
      await app.settle(2);
      await app.hear(nodeAdvert(at: 100, key: 7, snr: 5, lat: 46.6, lon: 8.3));
      // The same advert again, through a repeater.
      await app.hear(
        nodeAdvert(
          at: 100,
          key: 7,
          path: [
            [0xA1],
          ],
        ),
      );
      await app.hear(
        nodeAdvert(
          at: 101,
          key: 8,
          name: 'Far Hut',
          type: 1,
          snr: -7.5,
          path: [
            [0xA1],
            [0xB2],
          ],
        ),
      );
      final all = c.read(captureLiveProvider);
      expect(all, hasLength(2));
      final [first, second] = all;
      expect(first.nodeName, 'Ridge Relay');
      expect(first.nodeType, 'repeater');
      expect((first.pathLength, first.snr, first.rssi), (0, 5.0, -90));
      expect(first.recorderLatitude, 46.503);
      expect(first.nodeLatitude, closeTo(46.6, 1e-6));
      expect(first.frequencyKhz, 910525);
      expect(first.bandwidthHz, 62500);
      expect(first.transport, 'bluetooth');
      expect((second.pathLength, second.pathHex), (2, 'a1b2'));
      expect(second.nodeType, 'chat');

      rig.now = rig.now.add(const Duration(minutes: 5));
      await app.act(capture.stop);
      expect(c.read(coverageCaptureProvider), isNull);
      final kept = c.read(captureHistoryProvider).requireValue.single;
      expect((kept.count, kept.nodes, kept.interrupted), (2, 2, false));
      expect(kept.endedAt, rig.now);
      final data = await app.run(
        () => app.store.setting('$captureDataPrefix${kept.id}'),
      );
      expect(readCaptureData(data), hasLength(2));
      await app.close();
    });

    testWidgets('GPS is asked while standing still', (tester) async {
      final (app, c) = await open(tester, radioAt: (40, -75));
      final capture = c.read(coverageCaptureProvider.notifier);
      await app.act(capture.start);
      // Not one position arrives by itself.
      for (var i = 0; i < 6; i++) {
        rig.now = rig.now.add(coverageProbeEvery);
        rig.probe = rig.fix(46.503, 8.253);
        await tester.pump(coverageProbeEvery);
        await app.settle(1);
      }
      await app.hear(nodeAdvert(at: 100, key: 7));
      var seen = c.read(captureLiveProvider).last;
      expect((seen.recorderLatitude, seen.positionSource), (46.503, 'phone'));

      // Without GPS for minutes there is no place, and the one set in the
      // radio isn't taken for it.
      rig.probe = null;
      rig.now = rig.now.add(const Duration(minutes: 5));
      await app.hear(nodeAdvert(at: 101, key: 7));
      seen = c.read(captureLiveProvider).last;
      expect((seen.recorderLatitude, seen.positionSource), (null, null));

      await app.act(capture.stop);
      final asked = rig.probes;
      await tester.pump(coverageProbeEvery * 3);
      expect(rig.probes, asked);
      await app.close();
    });

    testWidgets('a phone without a position uses the radio’s, and says so', (
      tester,
    ) async {
      final (app, c) = await open(tester, radioAt: (40, -75));
      final capture = c.read(coverageCaptureProvider.notifier);
      await app.act(capture.start);
      await app.hear(nodeAdvert(at: 100, key: 7));
      final seen = c.read(captureLiveProvider).single;
      expect((seen.recorderLatitude, seen.positionSource), (40, 'radio'));
      await app.act(capture.stop);
      await app.close();
    });

    testWidgets('a session the app closed on is kept as interrupted', (
      tester,
    ) async {
      final (app, c) = await open(
        tester,
        before: (app) async {
          await app.store.saveSetting(
            captureIndexKey,
            '[{"id":"9","start":1000,"count":0,"nodes":0}]',
          );
          await app.store.saveSetting(
            '${captureDataPrefix}9',
            jsonEncode([_seen('ab').toJson()]),
          );
        },
      );
      final s = c.read(captureHistoryProvider).requireValue.single;
      expect(s.interrupted, isTrue);
      expect(s.endedAt, DateTime.utc(2026, 12, 30, 12));
      expect((s.count, s.nodes), (1, 1));
      await app.close();
    });

    testWidgets('the oldest of 20 makes room, and it says so', (tester) async {
      final (app, c) = await open(
        tester,
        before: (app) async {
          await app.store.saveSetting(
            captureIndexKey,
            jsonEncode([
              for (var i = 0; i < captureSessionsMax; i++)
                {'id': '$i', 'start': 1000 + i, 'end': 2000 + i},
            ]),
          );
          await app.store.saveSetting('${captureDataPrefix}0', '[]');
        },
      );
      final capture = c.read(coverageCaptureProvider.notifier);
      expect(await app.act(capture.start), CaptureNotice.oldestRemoved);
      await app.act(capture.stop);
      final kept = c.read(captureHistoryProvider).requireValue;
      expect(kept, hasLength(captureSessionsMax));
      expect(kept.any((s) => s.id == '0'), isFalse);
      expect(
        await app.run(() => app.store.setting('${captureDataPrefix}0')),
        isNull,
      );
      await app.act(() => deleteCapture(app.store, '5'));
      expect(
        c.read(captureHistoryProvider).requireValue,
        hasLength(captureSessionsMax - 1),
      );
      await app.close();
    });

    testWidgets('needs a radio, and the cover shows nothing of it', (
      tester,
    ) async {
      final (app, c) = await open(tester);
      final capture = c.read(coverageCaptureProvider.notifier);
      await app.setConnected(false);
      expect(await app.act(capture.start), CaptureNotice.noRadio);
      await app.setConnected(true);
      await app.act(capture.start);
      await app.hear(nodeAdvert(at: 100, key: 7));
      expect(c.read(captureLiveProvider), hasLength(1));
      await app.act(capture.stop);
      c.read(coverModeProvider.notifier).raise();
      await app.settle();
      expect(c.read(captureHistoryProvider).requireValue, isEmpty);
      expect(c.read(captureLiveProvider), isEmpty);
      await app.close();
    });
  });
}
