import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/live_sensor.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/telemetry_live.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Shown extends ConnectionController {
  _Shown(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;

  void show(RadioConnectionState next) => state = next;
}

void main() {
  group('subscribe request', () {
    test('is type, tag, seconds, a zero, the length, then each reading', () {
      final bytes = liveSubscribeRequest(
        tag: 0x11223344,
        seconds: 3600,
        thresholds: const [
          LiveThreshold(2, LppKind.temperature, 0.5),
          LiveThreshold(2, LppKind.humidity, 2),
          LiveThreshold(3, LppKind.barometer, 1),
        ],
      );
      expect(bytes, [
        8,
        0x44, 0x33, 0x22, 0x11, // tag, low byte first
        0x10, 0x0E, // 3600 s, low byte first
        0,
        11, // bytes of thresholds
        2, 103, 0, 5, // 0.5 °C in tenths, high byte first
        2, 104, 4, // 2 % in halves, one byte
        3, 115, 0, 10, // 1 hPa in tenths
      ]);
    });

    test('carries 6 and 18 hours and a tag with the top bit set', () {
      final six = liveSubscribeRequest(
        tag: 0xFFEEDDCC,
        seconds: 6 * 3600,
        thresholds: const [LiveThreshold(1, LppKind.voltage, 0.1)],
      );
      expect(six.sublist(1, 5), [0xCC, 0xDD, 0xEE, 0xFF]);
      expect(six.sublist(5, 7), [0x60, 0x54]);
      expect(six.sublist(7), [0, 4, 1, 116, 0, 10]);
      final eighteen = liveSubscribeRequest(
        tag: 1,
        seconds: 18 * 3600,
        thresholds: const [LiveThreshold(1, LppKind.voltage, 0.1)],
      );
      expect(eighteen.sublist(5, 7), [0x20, 0xFD]);
    });

    test('steps use the reading\u2019s own scale and never fall to zero', () {
      expect(const LiveThreshold(1, LppKind.current, 0.05).raw, 50);
      expect(const LiveThreshold(1, LppKind.luminosity, 50).raw, 50);
      expect(const LiveThreshold(1, LppKind.concentration, 50).raw, 50);
      expect(const LiveThreshold(1, LppKind.percentage, 5).raw, 5);
      expect(const LiveThreshold(1, LppKind.analogInput, 0.1).raw, 10);
      expect(const LiveThreshold(1, LppKind.altitude, 10).raw, 10);
      expect(const LiveThreshold(1, LppKind.temperature, 0.001).raw, 1);
      expect(const LiveThreshold(1, LppKind.humidity, 500).raw, 0xFF);
      expect(const LiveThreshold(1, LppKind.temperature, 99999).raw, 0xFFFF);
    });

    test('default steps', () {
      expect(defaultLiveStep(LppKind.temperature), 0.5);
      expect(defaultLiveStep(LppKind.humidity), 2);
      expect(defaultLiveStep(LppKind.barometer), 1);
      expect(defaultLiveStep(LppKind.voltage), 0.1);
      expect(defaultLiveStep(LppKind.current), 0.05);
      expect(defaultLiveStep(LppKind.luminosity), 50);
      expect(defaultLiveStep(LppKind.concentration), 50);
      expect(defaultLiveStep(LppKind.percentage), 5);
      expect(defaultLiveStep(LppKind.analogInput), 0.1);
      expect(defaultLiveStep(LppKind.analogOutput), 0.1);
      expect(defaultLiveStep(LppKind.altitude), 10);
    });

    test('14 bytes of thresholds is the limit: three two-byte readings', () {
      const three = [
        LiveThreshold(1, LppKind.temperature, 0.5),
        LiveThreshold(1, LppKind.barometer, 1),
        LiveThreshold(1, LppKind.voltage, 0.1),
      ];
      expect(liveThresholdBytes(three), 12);
      expect(
        liveSubscribeRequest(tag: 1, seconds: 60, thresholds: three)[8],
        12,
      );
      // Two one-byte readings and two two-byte ones fill it exactly.
      const full = [
        LiveThreshold(1, LppKind.temperature, 0.5),
        LiveThreshold(1, LppKind.voltage, 0.1),
        LiveThreshold(1, LppKind.humidity, 2),
        LiveThreshold(1, LppKind.percentage, 5),
      ];
      expect(liveThresholdBytes(full), 14);
      expect(
        liveSubscribeRequest(tag: 1, seconds: 60, thresholds: full),
        hasLength(9 + 14),
      );
      expect(
        () => liveSubscribeRequest(
          tag: 1,
          seconds: 60,
          thresholds: const [...three, LiveThreshold(2, LppKind.altitude, 10)],
        ),
        throwsArgumentError,
      );
    });

    test('refuses nothing to watch, wide readings and a time out of range', () {
      expect(
        () => liveSubscribeRequest(tag: 1, seconds: 60, thresholds: const []),
        throwsArgumentError,
      );
      expect(liveWatchable(LppKind.gps), isFalse);
      expect(liveWatchable(LppKind.accelerometer), isFalse);
      expect(liveWatchable(LppKind.frequency), isFalse);
      expect(liveWatchable(LppKind.temperature), isTrue);
      expect(
        () => liveSubscribeRequest(
          tag: 1,
          seconds: 60,
          thresholds: const [LiveThreshold(1, LppKind.frequency, 1)],
        ),
        throwsArgumentError,
      );
      for (final seconds in [0, 0x10000]) {
        expect(
          () => liveSubscribeRequest(
            tag: 1,
            seconds: seconds,
            thresholds: const [LiveThreshold(1, LppKind.voltage, 0.1)],
          ),
          throwsArgumentError,
        );
      }
    });

    test('unsubscribe is the single byte 9', () {
      expect(liveUnsubscribeRequest(), [9]);
    });
  });

  group('answer', () {
    test(
      'gives the seconds granted and the region after two skipped bytes',
      () {
        final grant = parseLiveGrant([
          0x10, 0x0E, 0xAA, 0xBB, ...'ridge'.codeUnits, 0, 0, 0, //
        ])!;
        expect(grant.seconds, 3600);
        expect(grant.region, 'ridge');
      },
    );

    test('zero seconds is a refusal', () {
      expect(parseLiveGrant([0, 0, 0, 0])!.seconds, 0);
    });

    test('cut short: no region, or nothing at all', () {
      final bare = parseLiveGrant([0x20, 0xFD])!;
      expect(bare.seconds, 64800);
      expect(bare.region, '');
      expect(parseLiveGrant([0x20, 0xFD, 1])!.region, '');
      expect(parseLiveGrant([0x20]), isNull);
      expect(parseLiveGrant(const []), isNull);
    });
  });

  group('update', () {
    test('is the sensor\u2019s clock and then the readings', () {
      final update = parseLiveUpdate([
        0x00, 0xF1, 0x53, 0x65, // 1700000000
        2, 103, 0x00, 0xD7, // 21.5 °C
        2, 104, 90, // 45 %
      ])!;
      expect(update.sensorTime, 1700000000);
      expect(update.readings, [
        const LppReading(2, LppKind.temperature, [21.5]),
        const LppReading(2, LppKind.humidity, [45]),
      ]);
      expect(update.lpp, [2, 103, 0x00, 0xD7, 2, 104, 90]);
    });

    test('a reading cut short is dropped, the ones before it kept', () {
      final update = parseLiveUpdate([
        1, 0, 0, 0, //
        2, 103, 0x00, 0xD7,
        3, 115, 0x27, // half a pressure reading
      ])!;
      expect(update.readings, [
        const LppReading(2, LppKind.temperature, [21.5]),
      ]);
    });

    test('only a clock is an update with no readings', () {
      final update = parseLiveUpdate([1, 0, 0, 0])!;
      expect(update.sensorTime, 1);
      expect(update.readings, isEmpty);
    });

    test('a clock cut short is nothing', () {
      expect(parseLiveUpdate([1, 2, 3]), isNull);
      expect(parseLiveUpdate(const []), isNull);
    });
  });

  test('what can be ticked is every reading of the last replies', () {
    TelemetrySample sample(int id, List<int> data) => TelemetrySample(
      id: id,
      radioKey: 'r',
      nodeKey: 'n',
      at: id * 60000,
      data: Uint8List.fromList(data),
    );
    final choices = liveChoices([
      // A full reply, then a live update with only the temperature.
      sample(1, [2, 104, 90, 2, 103, 0x00, 0xD7, 1, 116, 0x01, 0x86]),
      sample(2, [2, 103, 0x00, 0xE1]),
    ]);
    expect(choices, [
      const LppReading(1, LppKind.voltage, [3.9]),
      const LppReading(2, LppKind.temperature, [22.5]),
      const LppReading(2, LppKind.humidity, [45]),
    ]);
    expect(liveChoices(const []), isEmpty);
  });

  group('auto refresh choices', () {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    late MeshDatabase db;
    setUp(() => db = MeshDatabase.inMemory());
    tearDown(() => db.close());

    test('start at every 20 s, 10 times, and are kept per contact', () async {
      final store = MeshStore(db);
      expect(await loadAutoRefresh(store, 'radio', 'aa'), (
        seconds: 20,
        times: 10,
      ));
      await saveAutoRefresh(store, 'radio', 'aa', (seconds: 120, times: 3));
      expect(await loadAutoRefresh(store, 'radio', 'aa'), (
        seconds: 120,
        times: 3,
      ));
      expect(await loadAutoRefresh(store, 'radio', 'bb'), (
        seconds: 20,
        times: 10,
      ));
    });

    test('saved values out of range are pulled back in', () async {
      final store = MeshStore(db);
      await store.saveSetting(
        'telemetry_auto_v1:radio:aa',
        '{"seconds":5,"times":99}',
      );
      expect(await loadAutoRefresh(store, 'radio', 'aa'), (
        seconds: 10,
        times: 10,
      ));
      await store.saveSetting('telemetry_auto_v1:radio:aa', 'nope');
      expect(await loadAutoRefresh(store, 'radio', 'aa'), autoRefreshDefault);
    });
  });

  group('while waiting for the answer to Extend', () {
    const tag = 0x01020304;
    const thresholds = [LiveThreshold(2, LppKind.temperature, 0.5)];
    final sensor = '51' * 32;
    late MeshDatabase db;
    late FakeRadioLink link;
    late ScriptedRadio radio;
    late MeshSync sync;
    late ProviderContainer container;

    setUp(() async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      db = MeshDatabase.inMemory();
      link = FakeRadioLink();
      radio = ScriptedRadio(link)
        ..contacts.add(
          contactFrame('Creek Sensor', keyByte: 0x51, type: NodeType.sensor),
        );
      sync = MeshSync(
        RadioSession(link),
        MeshStore(db),
        // An answer that never comes is given up on after this.
        serverReplyFloor: const Duration(milliseconds: 700),
        serverReplyGrace: Duration.zero,
      );
      await sync.start();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(
            () => _Shown(
              Connected(
                radio: sync.radio!,
                sync: sync,
                target: const BleTarget(
                  deviceId: 'aa',
                  label: 'Test',
                  rssi: -60,
                ),
              ),
            ),
          ),
          liveTagProvider.overrideWithValue(() => tag),
          messageNotifierProvider.overrideWithValue(FakeNotifier()),
        ],
      );
      container.listen(liveSensorProvider(sensor), (_, _) {});
    });
    tearDown(() async {
      container.dispose();
      await sync.stop();
      await db.close();
    });

    LiveSensor live() => container.read(liveSensorProvider(sensor).notifier);
    LiveSensorState state() => container.read(liveSensorProvider(sensor));
    Future<void> wait(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    /// Starts updates the sensor grants for [seconds], and then has it
    /// answer nothing more.
    Future<void> startFor(int seconds) async {
      radio.answers[(0x51, liveSubscribeType)] = (_) => [seconds, 0];
      await live().start(
        thresholds: thresholds,
        hours: 1,
        name: 'Creek Sensor',
      );
      expect(state().active, isTrue);
      radio.answers.clear();
    }

    void push() => link.emit([
      PushCode.binaryResponse,
      0,
      ...u32(tag),
      ...u32(1700000000),
      2,
      103,
      0,
      0xE1,
    ]);

    test('updates that ran out stay ended when no answer comes', () async {
      await startFor(1);
      await wait(600);
      final extending = live().extend();
      await wait(550);
      expect(state().active, isFalse);
      expect(state().starting, isTrue);
      await extending;
      expect(state().active, isFalse, reason: 'nothing brings it back');
      expect(state().starting, isFalse);
      expect(state().ended, isTrue);
      expect(state().problem, LiveProblem.noAnswer);
    });

    test('a stop counts, also when the sensor then says yes', () async {
      await startFor(100);
      final extending = live().extend();
      await wait(100);
      final stopping = live().stop();
      expect(state().active, isFalse);
      // The answer to the extension, the second request, arrives after it.
      link.emit([PushCode.binaryResponse, 0, ...u32(0xD1), 100, 0]);
      await extending;
      await stopping;
      expect(state().active, isFalse);
      expect(state().problem, isNull);
    });

    test('a stop counts when no answer comes', () async {
      await startFor(100);
      final extending = live().extend();
      await wait(100);
      final stopping = live().stop();
      await extending;
      await stopping;
      expect(state().active, isFalse);
      expect(state().problem, isNull, reason: 'nobody waits for it');
    });

    test('updates that arrive are kept, and it still waits', () async {
      await startFor(100);
      final extending = live().extend();
      await wait(50);
      push();
      await wait(50);
      expect(state().count, 1);
      expect(state().starting, isTrue);
      await extending;
      expect(state().active, isTrue);
      expect(state().problem, LiveProblem.noAnswer);
      expect(state().count, 1);
      expect(state().updates, hasLength(1));
      expect(state().latest.single.value, 22.5);
    });

    test('Extend without a radio leaves the updates running', () async {
      await startFor(100);
      (container.read(connectionProvider.notifier) as _Shown).show(
        const Disconnected(),
      );
      await live().extend();
      expect(state().active, isTrue);
      expect(state().problem, LiveProblem.notConnected);
    });
  });
}
