import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/network_scan.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/saved_networks.dart';
import 'package:notoryx_core/app/wardrive.dart';
import 'package:notoryx_core/data/data.dart' show scanRestoreSetting;
import 'package:notoryx_core/presets/area_preset.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/offscreen_app.dart';
import '../support/radio_frames.dart';

AreaPreset preset(String name, double f, {int sf = 7}) => AreaPreset(
  id: name,
  name: name,
  latitude: 0,
  longitude: 0,
  radiusKm: 0,
  frequencyMhz: f,
  bandwidthKhz: 62.5,
  spreadingFactor: sf,
  codingRate: 5,
  updated: '',
);

RadioSettings settings(double f, {int sf = 7}) =>
    (frequencyMhz: f, bandwidthKhz: 62.5, spreadingFactor: sf, codingRate: 5);

ScanTarget target(String name, double f) =>
    ScanTarget(name: name, settings: settings(f), source: ScanSource.preset);

Future<LatLng?> _here() async => const LatLng(35, -83);

void main() {
  final current = settings(910.525);

  test('targets: own band, each setting once, the one in use first', () {
    final c = scanTargets(
      current: current,
      heard: [
        NetworkSighting(
          name: 'then',
          settings: settings(912),
          at: DateTime.utc(2026),
          packets: 1,
        ),
      ],
      saved: [
        SavedNetwork(name: 'Valley', settings: settings(912)),
        SavedNetwork(name: 'Lake', settings: settings(915)),
      ],
      presets: [
        preset('USA', 910.525),
        preset('Canada', 910.525),
        preset('SoCal', 927.875),
        preset('EU', 869.618),
        preset('Other SF', 910.525, sf: 8),
      ],
    );
    expect(
      [for (final t in c) (t.name, t.source)],
      [
        ('USA', ScanSource.current),
        ('Valley', ScanSource.heard),
        ('Lake', ScanSource.saved),
        ('SoCal', ScanSource.preset),
        ('Other SF', ScanSource.preset),
      ],
    );
    expect(scanTargets(current: current).single.name, isEmpty);
  });

  test('what to put back survives saving', () {
    final r = ScanRestore(
      settings: current,
      repeats: true,
      manualAdd: false,
      autoAdd: const AutoAddConfig(flags: 6, maxHops: 3),
    );
    final back = ScanRestore.decode(r.encode())!;
    expect(back.settings, current);
    expect((back.repeats, back.manualAdd), (true, false));
    expect((back.autoAdd!.flags, back.autoAdd!.maxHops), (6, 3));
    for (final bad in [null, 'junk', '{}', '[]']) {
      expect(ScanRestore.decode(bad), isNull);
    }
  });

  test('the radio always goes back, even when it stops on the way', () async {
    final done = <String>[];
    await expectLater(
      runScan(
        targets: [target('A', 910), target('B', 911)],
        apply: (t) async => done.add(t.name),
        listen: (t) async {
          if (t.name == 'B') throw StateError('radio gone');
          return ScanResult(target: t);
        },
        restore: () async => done.add('back'),
      ),
      throwsStateError,
    );
    expect(done, ['A', 'B', 'back']);
  });

  test('a network the radio refuses is noted, and the rest tried', () async {
    final results = await runScan(
      targets: [target('A', 910), target('B', 911)],
      apply: (t) async {
        if (t.name == 'A') {
          throw const RadioRejected(RadioErrorCode.illegalArgument);
        }
      },
      listen: (t) async => ScanResult(target: t, packets: 1),
      restore: () async {},
    );
    expect(results.first.error, isNotNull);
    expect(results.last.packets, 1);
  });

  test('cancelling stops early and still goes back', () async {
    final done = <String>[];
    var stop = false;
    final results = await runScan(
      targets: [target('A', 910), target('B', 911), target('C', 912)],
      apply: (t) async => done.add(t.name),
      listen: (t) async {
        stop = true;
        return ScanResult(target: t);
      },
      restore: () async => done.add('back'),
      cancelled: () => stop,
    );
    expect(results, hasLength(1));
    expect(done, ['A', 'back']);
  });

  group('with a radio', () {
    late OffscreenApp app;

    Future<void> open({void Function(OffscreenApp app)? prepare}) async {
      app = await OffscreenApp.open(
        prepare: (app) {
          app.radio
            ..autoAddFlags = 6
            ..autoAddMaxHops = 2;
          prepare?.call(app);
        },
        overrides: [
          scanTimingProvider.overrideWithValue((
            settle: const Duration(milliseconds: 5),
            answers: const Duration(milliseconds: 40),
            more: const Duration(milliseconds: 20),
            retry: const Duration(milliseconds: 5),
          )),
          allowedPhonePositionProvider.overrideWithValue(_here),
        ],
      );
      app.container
        ..listen(scanRestoreProvider, (_, _) {})
        ..listen(networkScanProvider, (_, _) {})
        ..listen(scanBlockedProvider, (_, _) {});
      await settle();
    }

    tearDown(() => app.close());

    NetworkScan scan() => app.container.read(networkScanProvider.notifier);
    ScanState state() => app.container.read(networkScanProvider);
    Future<String?> pending() =>
        app.store.setting(scanRestoreSetting(app.radioKey));

    void expectBack() {
      expect(app.radio.frequencyKhz, 910525);
      expect(app.radio.manualAdd, isFalse);
      expect((app.radio.autoAddFlags, app.radio.autoAddMaxHops), (6, 2));
    }

    test('finds repeaters, saves them, and puts everything back', () async {
      await open(
        prepare: (app) {
          final answer = app.radio.link.onSend!;
          app.link.onSend = (frame) {
            if (frame[0] == CommandCode.sendControlData) {
              // Only the second network has anyone on it, and strangers
              // aren't added meanwhile.
              expect(app.radio.manualAdd, isTrue);
              expect(app.radio.autoAddFlags, 0);
              app.radio.nearRepeaters.clear();
              if (app.radio.frequencyKhz == 912000) {
                app.radio.nearRepeaters[0xAB] = (there: 5, here: 3, rssi: -95);
              }
            }
            return answer(frame);
          };
        },
      );
      await scan().start([target('A', 911), target('B', 912)]);
      expect(state().running, isFalse);
      expect(state().problem, isNull);
      expect([for (final r in state().results) r.hits.length], [0, 1]);
      expectBack();
      expect(await pending(), isNull);
      final seen = decodeSightings(await app.store.setting(sightingsSetting));
      expect(seen.single.name, 'B');
      expect(seen.single.settings, settings(912));
      expect((seen.single.latitude, seen.single.bestRssi), (35, -95));
      expect(seen.single.nodes, ['ABABABAB']);
    });

    test('a thorough scan sends nothing', () async {
      await open();
      final running = scan().start([
        target('A', 911),
      ], listenOnly: const Duration(milliseconds: 80));
      await settle(50);
      app.link.emit(heardAdvertFrame(at: 1));
      await running;
      expect(app.radio.discoverPings, 0);
      expect(state().results.single.packets, 1);
      expect(state().results.single.nodes.values, ['Test Node']);
      expectBack();
    });

    test('cancelling ends the wait and puts the radio back', () async {
      await open();
      final running = scan().start([
        target('A', 911),
        target('B', 912),
      ], listenOnly: const Duration(minutes: 1));
      await settle(60);
      expect(app.radio.frequencyKhz, 911000);
      expect(await pending(), isNotNull);
      scan().cancel();
      await running;
      expectBack();
      expect(await pending(), isNull);
    });

    test(
      'a link lost on the way is put right at the next connection',
      () async {
        await open();
        final running = scan().start([
          target('A', 911),
          target('B', 912),
        ], listenOnly: const Duration(milliseconds: 100));
        await settle(50);
        app.link.drop();
        app.disconnect();
        await running;
        expect(app.radio.frequencyKhz, 911000, reason: 'nobody can reach it');
        expect(state().problem, ScanProblem.notRestored);
        expect(await pending(), isNotNull);

        await app.reconnect(FakeRadioLink());
        await settle(100);
        expectBack();
        expect(await pending(), isNull);
        expect(state().problem, isNull);
      },
    );

    test('a scan the app closed on is undone when it opens', () async {
      app = await OffscreenApp.open();
      app.radio
        ..frequencyKhz = 912000
        ..manualAdd = true;
      await app.store.saveSetting(
        scanRestoreSetting(app.radioKey),
        ScanRestore(
          settings: current,
          manualAdd: false,
          autoAdd: const AutoAddConfig(flags: 6, maxHops: 2),
        ).encode(),
      );
      app.container.listen(scanRestoreProvider, (_, _) {});
      await settle(100);
      expectBack();
      expect(await pending(), isNull);
    });

    test('not while something else needs the radio', () async {
      await open();
      app.container.read(wardriveProvider.notifier).state = 1;
      await settle();
      expect(app.container.read(scanBlockedProvider), ScanProblem.drive);
      await scan().start([target('A', 911)]);
      expect(state().problem, ScanProblem.drive);
      expect(app.radio.radioParamChanges, 0);
      app.container.read(wardriveProvider.notifier).state = null;
      app.disconnect();
      await settle();
      expect(app.container.read(scanBlockedProvider), ScanProblem.noRadio);
    });
  });
}
