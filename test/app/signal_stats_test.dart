import 'dart:math' as math;
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/signal_stats.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

class _Connection extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();

  void show(RadioConnectionState next) => state = next;
}

RxLog _log(int rssi, double snr) =>
    RxLog(snr: snr, rssi: rssi, packet: Uint8List(0));

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('spread', () {
    test('matches the plain sums', () {
      final values = [for (var i = 0; i < 500; i++) math.sin(i) * 20 - 90];
      final mean = values.reduce((a, b) => a + b) / values.length;
      final variance =
          values.fold(0.0, (sum, v) => sum + (v - mean) * (v - mean)) /
          values.length;
      final all = Spread.of(values);
      expect(all.count, 500);
      expect(all.mean, closeTo(mean, 1e-9));
      expect(all.deviation, closeTo(math.sqrt(variance), 1e-9));
      expect(all.low, values.reduce(math.min));
      expect(all.high, values.reduce(math.max));
      // The same however it's split up.
      final parts = Spread.of(values.take(13))
          .and(Spread.none)
          .and(Spread.of(values.skip(13)));
      expect(parts.mean, closeTo(all.mean, 1e-9));
      expect(parts.deviation, closeTo(all.deviation, 1e-9));
    });

    test('one reading, or none, has no spread', () {
      expect(Spread.of([-90]).deviation, 0);
      expect(Spread.none.deviation, 0);
    });
  });

  group('counting', () {
    late DateTime now;
    late ProviderContainer app;
    late _Connection connection;
    late MeshDatabase appDb;
    final open = <(MeshSync, MeshDatabase)>[];

    Future<(Connected, FakeRadioLink)> radio(String key) async {
      final link = FakeRadioLink();
      ScriptedRadio(link);
      final db = MeshDatabase.inMemory();
      final sync = MeshSync(RadioSession(link), MeshStore(db));
      open.add((sync, db));
      final radio = await sync.start(now: now);
      return (
        Connected(
          radio: (key: key, self: radio.self, device: radio.device),
          sync: sync,
          target: const BleTarget(deviceId: 'aa', label: 'Radio', rssi: -60),
        ),
        link,
      );
    }

    setUp(() {
      now = DateTime(2026, 12, 29, 12);
      connection = _Connection();
      appDb = MeshDatabase.inMemory();
      app = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(appDb),
          connectionProvider.overrideWith(() => connection),
          safetyClockProvider.overrideWithValue(() => now),
        ],
      )..listen(signalStatsProvider, (_, _) {});
    });

    tearDown(() async {
      app.dispose();
      for (final (sync, db) in open) {
        await sync.stop();
        await db.close();
      }
      open.clear();
      await appDb.close();
    });

    Future<void> shown() => Future<void>.delayed(
      signalStatsPace + const Duration(milliseconds: 50),
    );

    test('follows the connection and never mixes two radios', () async {
      final (first, link) = await radio('one');
      connection.show(first);
      await Future<void>.delayed(Duration.zero);
      link.emit([PushCode.rxLog, 20, -90 & 0xFF, 1, 2]);
      link.emit([PushCode.rxLog, 0, -100 & 0xFF, 1, 2]);
      await shown();
      var stats = app.read(signalStatsProvider);
      expect(stats.radioKey, 'one');
      expect(stats.packets, 2);
      expect(stats.rssi.mean, -95);
      expect(stats.snr.high, 5);

      // Still there to read after the radio went.
      connection.show(const Disconnected());
      await Future<void>.delayed(Duration.zero);
      expect(app.read(signalStatsProvider).packets, 2);

      final (second, _) = await radio('two');
      connection.show(second);
      await Future<void>.delayed(Duration.zero);
      stats = app.read(signalStatsProvider);
      expect((stats.radioKey, stats.packets), ('two', 0));

      // The first one's late packets don't count either.
      link.emit([PushCode.rxLog, 20, -90 & 0xFF, 1, 2]);
      await shown();
      expect(app.read(signalStatsProvider).packets, 0);
    });

    test('the same radio starts again on a new connection', () async {
      final (first, link) = await radio('one');
      connection.show(first);
      await Future<void>.delayed(Duration.zero);
      link.emit([PushCode.rxLog, 20, -90 & 0xFF, 1, 2]);
      await shown();
      expect(app.read(signalStatsProvider).packets, 1);
      final (again, _) = await radio('one');
      connection.show(again);
      await Future<void>.delayed(Duration.zero);
      expect(app.read(signalStatsProvider).packets, 0);
    });

    test(
      'minutes add up, a time can be chosen, and it can be cleared',
      () async {
        final (first, _) = await radio('one');
        connection.show(first);
        await Future<void>.delayed(Duration.zero);
        final counter = app.read(signalStatsProvider.notifier);
        for (var i = 0; i < 120; i++) {
          counter
            ..add(_log(-80 - i % 2, 4))
            ..add(_log(-80 - i % 2, 6));
          now = now.add(const Duration(minutes: 1));
        }
        // A clock set back a little doesn't start an older minute.
        final kept = now;
        now = now.subtract(const Duration(minutes: 2));
        counter.add(_log(-80, 5));
        now = kept;
        await shown();
        final stats = app.read(signalStatsProvider);
        expect(stats.packets, 241);
        expect(stats.minutes, hasLength(120));
        expect(stats.minutes.last.rssi.count, 3);
        final half = stats.within(const Duration(minutes: 30), now);
        expect(half.minutes, hasLength(30));
        expect(half.rssi.count, 61);
        expect(half.snr.mean, closeTo(5, 1e-9));
        expect(stats.within(null, now).rssi.count, 241);

        counter.clear();
        expect(app.read(signalStatsProvider).packets, 0);
        expect(app.read(signalStatsProvider).since, now);
      },
    );

    test('minutes go on after the clock was set back', () async {
      final (first, _) = await radio('one');
      connection.show(first);
      await Future<void>.delayed(Duration.zero);
      final counter = app.read(signalStatsProvider.notifier);
      for (var i = 0; i < 60; i++) {
        counter.add(_log(-80, 5));
        now = now.add(const Duration(minutes: 1));
      }
      now = now.subtract(const Duration(minutes: 30));
      final back = now;
      for (var i = 0; i < 10; i++) {
        counter.add(_log(-80, 5));
        now = now.add(const Duration(minutes: 1));
      }
      await shown();
      final stats = app.read(signalStatsProvider);
      expect(stats.packets, 70);
      expect(stats.minutes.last.start, back.add(const Duration(minutes: 9)));
      expect(stats.minutes, hasLength(40));
      expect(stats.within(const Duration(minutes: 5), now).rssi.count, 5);
    });

    test('a day of minutes is kept, and the totals go on', () async {
      final (first, _) = await radio('one');
      connection.show(first);
      await Future<void>.delayed(Duration.zero);
      final counter = app.read(signalStatsProvider.notifier);
      for (var i = 0; i < signalMinutesKept + 30; i++) {
        counter.add(_log(-90, 1));
        now = now.add(const Duration(minutes: 1));
      }
      await shown();
      final stats = app.read(signalStatsProvider);
      expect(stats.minutes, hasLength(signalMinutesKept));
      expect(stats.packets, signalMinutesKept + 30);
    });
  });

  test('the file has a line for each minute', () {
    final csv = signalCsv([
      (
        start: DateTime.utc(2026, 12, 29, 12),
        rssi: Spread.of([-90, -100]),
        snr: Spread.of([4, 6]),
      ),
    ]);
    expect(csv.split('\r\n')[1], contains(',2,-100.0,-95.0,-90.0,5.0,4.0'));
    expect(csv.split('\r\n'), hasLength(3));
  });
}
