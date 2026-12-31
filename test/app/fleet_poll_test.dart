import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/fleet_poll.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/remote_busy.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/fake_fleet_radio.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  var now = DateTime.utc(2026, 12, 30, 12);
  final ridge = '01' * 32, creek = '02' * 32, barn = '03' * 32;

  late MeshDatabase db;
  late FleetStore store;
  late FakeFleetRadio radio;
  late MemoryFleetSecrets secrets;
  late FakeTimers timers;

  setUp(() {
    now = DateTime.utc(2026, 12, 30, 12);
    db = MeshDatabase.inMemory();
    store = FleetStore(MeshStore(db));
    radio = FakeFleetRadio();
    secrets = MemoryFleetSecrets();
    timers = FakeTimers();
  });
  tearDown(() => db.close());

  Future<void> turn() => Future<void>.delayed(const Duration(milliseconds: 20));

  group('pacing', () {
    test(
      'pauses between items, not before the first or after the last',
      () async {
        timers.instant = true;
        final seen = <int>[];
        final done = await runPaced(
          [1, 2, 3],
          FleetPacer(timers.start),
          const Duration(seconds: 20),
          (i) async => seen.add(i),
        );
        expect(done, 3);
        expect(seen, [1, 2, 3]);
        expect(timers.asked, List.filled(2, const Duration(seconds: 20)));
      },
    );

    test('stop ends a pause at once and nothing more is done', () async {
      final pacer = FleetPacer(timers.start);
      final seen = <int>[];
      final run = runPaced(
        [1, 2, 3],
        pacer,
        const Duration(seconds: 20),
        (i) async => seen.add(i),
      );
      await turn();
      expect(seen, [1]);
      expect(timers.waiting, hasLength(1));
      pacer.stop();
      expect(await run, 1);
      expect(timers.waiting, isEmpty);
      expect(seen, [1]);
    });

    test('stop during work lets that one finish', () async {
      final pacer = FleetPacer(timers.start);
      final gate = Completer<void>();
      final seen = <int>[];
      final run = runPaced([1, 2], pacer, const Duration(seconds: 20), (
        i,
      ) async {
        await gate.future;
        seen.add(i);
      });
      await turn();
      pacer.stop();
      gate.complete();
      expect(await run, 1);
      expect(seen, [1]);
      expect(timers.asked, isEmpty);
    });
  });

  group('one poll', () {
    FleetPoller poller() => FleetPoller(
      radio: radio,
      store: store,
      secrets: secrets,
      clock: () => now,
    );
    Future<FleetRepeater> listed() async => (await store.load()).first;

    setUp(() async {
      await store.add(ridge, name: 'Ridge Relay');
      radio
        ..known.add(ridge)
        ..statuses[ridge] = fleetStatusOf(batteryMv: 4010, noiseFloor: -112)
        ..firmware[ridge] = 'v1.18.0 (Build: 1 Dec 2026)'
        ..neighbours[ridge] = 5;
      secrets.saved[ridge] = 'secret';
    });

    test(
      'logs in, reads the status, firmware and neighbours, and keeps them',
      () async {
        final health = await poller().poll(await listed(), fleetSize: 1);
        expect(radio.log, [
          'login 01',
          'status 01',
          'cmd 01 ver',
          'neighbours 01',
        ]);
        expect(radio.passwords[ridge], 'secret');
        expect(health.failure, isNull);
        expect(health.batteryMv, 4010);
        expect(health.noiseFloor, -112);
        expect(health.snr, 8.5);
        expect(health.upSeconds, 7200);
        expect(health.firmware, 'v1.18.0 (Build: 1 Dec 2026)');
        expect(health.neighbours, 5);
        expect((await listed()).health.batteryMv, 4010);
        expect(await store.history(ridge), hasLength(1));
      },
    );

    test(
      'asks for firmware again after 24 h and neighbours after 6 h',
      () async {
        await poller().poll(await listed(), fleetSize: 1);
        radio.log.clear();
        now = now.add(const Duration(hours: 6));
        await poller().poll(await listed(), fleetSize: 1);
        expect(radio.log, ['login 01', 'status 01']);

        radio.log.clear();
        now = now.add(const Duration(minutes: 1));
        await poller().poll(await listed(), fleetSize: 1);
        expect(radio.log, ['login 01', 'status 01', 'neighbours 01']);

        radio.log.clear();
        now = now.add(const Duration(hours: 18));
        await poller().poll(await listed(), fleetSize: 1);
        expect(radio.log, [
          'login 01',
          'status 01',
          'cmd 01 ver',
          'neighbours 01',
        ]);
        expect(await store.history(ridge), hasLength(4));
      },
    );

    test('no saved password logs in with an empty one', () async {
      secrets.saved.clear();
      await poller().poll(await listed(), fleetSize: 1);
      expect(radio.passwords[ridge], '');
    });

    test('says why a poll failed and keeps the older readings', () async {
      await poller().poll(await listed(), fleetSize: 1);
      final first = now;
      now = now.add(const Duration(hours: 1));

      radio.known.clear();
      var h = await poller().poll(await listed(), fleetSize: 1);
      expect(h.failure, FleetFailure.notInContacts);
      expect(h.batteryMv, 4010);
      expect(h.answeredAt!.isAtSameMomentAs(first), isTrue);
      expect(h.polledAt!.isAtSameMomentAs(now), isTrue);

      radio.known.add(ridge);
      radio.logins[ridge] = FleetLogin.refused;
      h = await poller().poll(await listed(), fleetSize: 1);
      expect(h.failure, FleetFailure.loginRefused);

      radio.logins[ridge] = FleetLogin.noAnswer;
      h = await poller().poll(await listed(), fleetSize: 1);
      expect(h.failure, FleetFailure.noAnswer);

      radio.logins[ridge] = FleetLogin.guest;
      radio.statuses.clear();
      h = await poller().poll(await listed(), fleetSize: 1);
      expect(h.failure, FleetFailure.noAnswer);

      radio.statuses[ridge] = fleetStatusOf();
      radio.onCommand = (_, _) => throw StateError('radio gone');
      now = now.add(const Duration(days: 2));
      h = await poller().poll(await listed(), fleetSize: 1);
      expect(h.failure, FleetFailure.other);

      expect((await listed()).health.failure, FleetFailure.other);
      expect(await store.history(ridge), hasLength(1));
    });

    test(
      'a missing firmware or neighbour answer doesn\u2019t fail the poll',
      () async {
        radio.firmware.clear();
        radio.neighbours.clear();
        final h = await poller().poll(await listed(), fleetSize: 1);
        expect(h.failure, isNull);
        expect(h.firmware, isNull);
        expect(h.neighbours, isNull);
      },
    );

    test('the firmware answer is tidied to one line', () {
      expect(cleanFirmware(null), isNull);
      expect(cleanFirmware('  '), isNull);
      expect(cleanFirmware('> v1.18.0\nmore'), 'v1.18.0');
      expect(cleanFirmware('-> v1.18.0'), 'v1.18.0');
      expect(cleanFirmware('x' * 80), hasLength(60));
    });
  });

  group('a run', () {
    late ProviderContainer container;
    FakeFleetRadio? connected;
    final ticks = <void Function()>[];

    setUp(() async {
      connected = radio;
      ticks.clear();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          fleetRadioProvider.overrideWith((ref) => connected),
          fleetSecretsProvider.overrideWithValue(secrets),
          fleetTimerProvider.overrideWithValue(timers.start),
          safetyClockProvider.overrideWithValue(() => now),
          fleetTickerProvider.overrideWithValue((tick) {
            ticks.add(tick);
            return Timer(const Duration(days: 1), () {});
          }),
        ],
      );
      for (final (key, name) in [
        (ridge, 'Ridge Relay'),
        (creek, 'Creek'),
        (barn, 'Barn'),
      ]) {
        await store.add(key, name: name);
        radio
          ..known.add(key)
          ..statuses[key] = fleetStatusOf();
      }
      container.listen(fleetPollProvider, (_, _) {});
    });
    tearDown(() => container.dispose());

    FleetPolling polling() => container.read(fleetPollProvider.notifier);
    FleetPollState state() => container.read(fleetPollProvider);
    List<String> statusOrder() => [
      for (final l in radio.log)
        if (l.startsWith('status')) l,
    ];

    test('polls everyone in turn, 20 s apart, and reports progress', () async {
      final run = polling().pollAll();
      await turn();
      expect(state().running, isTrue);
      expect(state().done, 1);
      expect(state().total, 3);
      expect(statusOrder(), ['status 01']);
      // A second run can't start meanwhile.
      expect(await polling().pollAll(), isFalse);
      expect(timers.asked, [const Duration(seconds: 20)]);
      timers.fire();
      await turn();
      expect(state().done, 2);
      timers.fire();
      expect(await run, isTrue);
      expect(statusOrder(), ['status 01', 'status 02', 'status 03']);
      expect(state().running, isFalse);
      expect(state().done, 3);
      expect(timers.asked, hasLength(2));
      expect([
        for (final r in await store.load()) r.health.answeredAt,
      ], everyElement(isNotNull));
    });

    test('stop takes effect after the one being asked', () async {
      radio.hold = Completer<void>();
      final run = polling().pollAll();
      await turn();
      expect(state().current, ridge);
      polling().stop();
      expect(state().stopping, isTrue);
      radio.hold!.complete();
      radio.hold = null;
      expect(await run, isTrue);
      expect(statusOrder(), ['status 01']);
      expect(state().running, isFalse);
      expect(state().done, 1);
      expect((await store.load()).first.health.answeredAt, isNotNull);
    });

    test('one repeater can be polled by itself', () async {
      expect(await polling().pollAll(only: creek), isTrue);
      expect(statusOrder(), ['status 02']);
      expect(timers.asked, isEmpty);
    });

    test('nothing runs with no radio', () async {
      connected = null;
      container.invalidate(fleetRadioProvider);
      expect(await polling().pollAll(), isFalse);
      expect(radio.log, isEmpty);
    });

    test('no poll starts while many repeaters are being changed', () async {
      timers.instant = true;
      final busy = container.read(remoteBusyProvider.notifier);
      final other = Object();
      expect(busy.take(other), isTrue);
      expect(await polling().pollAll(), isFalse);
      await container.read(fleetScheduleProvider.future);
      container.listen(fleetSchedulerProvider, (_, _) {});
      await container.read(fleetScheduleProvider.notifier).set(1);
      await turn();
      now = now.add(const Duration(hours: 2));
      ticks.last();
      await turn();
      expect(radio.log, isEmpty);
      busy.release(other);
      ticks.last();
      await turn();
      await turn();
      expect(statusOrder(), hasLength(3));
    });

    test('the schedule is off at first and keeps what is chosen', () async {
      expect(await container.read(fleetScheduleProvider.future), 0);
      await container.read(fleetScheduleProvider.notifier).set(5);
      expect(container.read(fleetScheduleProvider).value, 0);
      await container.read(fleetScheduleProvider.notifier).set(6);
      expect(container.read(fleetScheduleProvider).value, 6);
      container.invalidate(fleetScheduleProvider);
      expect(await container.read(fleetScheduleProvider.future), 6);
      await container.read(fleetScheduleProvider.notifier).set(0);
      container.invalidate(fleetScheduleProvider);
      expect(await container.read(fleetScheduleProvider.future), 0);
    });

    test('a scheduled poll runs when it is due, with a radio', () async {
      timers.instant = true;
      await container.read(fleetScheduleProvider.future);
      container.listen(fleetSchedulerProvider, (_, _) {});
      expect(ticks, isEmpty, reason: 'off by default');

      await container.read(fleetScheduleProvider.notifier).set(3);
      await turn();
      expect(ticks, hasLength(1));
      ticks.last();
      await turn();
      expect(radio.log, isEmpty, reason: 'not due yet');

      now = now.add(const Duration(hours: 3));
      ticks.last();
      await turn();
      await turn();
      expect(statusOrder(), ['status 01', 'status 02', 'status 03']);

      radio.log.clear();
      now = now.add(const Duration(hours: 2));
      ticks.last();
      await turn();
      expect(radio.log, isEmpty, reason: 'three hours from the last run');

      // No radio: the schedule stops asking.
      connected = null;
      container.invalidate(fleetRadioProvider);
      await turn();
      expect(ticks, hasLength(1));
      now = now.add(const Duration(hours: 5));
      await turn();
      expect(radio.log, isEmpty);
    });

    test('holds the radio for the whole run and gives it back', () async {
      bool taken() => container.read(remoteBusyProvider);
      final run = polling().pollAll();
      await turn();
      expect(taken(), isTrue);
      // Only the job that has it can give it back.
      container.read(remoteBusyProvider.notifier).release(Object());
      expect(taken(), isTrue);
      polling().stop();
      await run;
      expect(taken(), isFalse);

      // Also with nothing to poll.
      expect(await polling().pollAll(only: '09' * 32), isFalse);
      expect(taken(), isFalse);
    });

    test('goes on through the new connection after a short drop', () async {
      final run = polling().pollAll();
      await turn();
      final next = connected = FakeFleetRadio()
        ..known.addAll(radio.known)
        ..statuses.addAll(radio.statuses);
      container.invalidate(fleetRadioProvider);
      timers.instant = true;
      timers.fire();
      await run;
      expect(statusOrder(), ['status 01']);
      expect(next.log.where((l) => l.startsWith('status')), hasLength(2));
    });

    test('ends when the radio is gone, blaming no repeater', () async {
      final run = polling().pollAll();
      await turn();
      connected = null;
      container.invalidate(fleetRadioProvider);
      timers.instant = true;
      timers.fire();
      expect(await run, isTrue);
      expect(state().running, isFalse);
      expect(state().done, 1);
      expect(timers.asked, hasLength(1));
      final list = await store.load();
      expect(list.first.health.answeredAt, isNotNull);
      for (final r in list.skip(1)) {
        expect(r.health.polledAt, isNull);
        expect(r.health.failure, isNull);
      }
      expect(container.read(remoteBusyProvider), isFalse);
    });

    test('a clock that was ahead does not hold up the schedule', () async {
      timers.instant = true;
      await container.read(fleetScheduleProvider.future);
      container.listen(fleetSchedulerProvider, (_, _) {});
      now = now.add(const Duration(days: 30));
      await container.read(fleetScheduleProvider.notifier).set(6);
      await turn();
      now = now.subtract(const Duration(days: 30));
      ticks.last();
      await turn();
      await turn();
      expect(statusOrder(), hasLength(3));
      // From here it counts as usual.
      radio.log.clear();
      now = now.add(const Duration(hours: 5));
      ticks.last();
      await turn();
      expect(radio.log, isEmpty);
    });

    test('firmware read with a wrong clock is asked for again', () async {
      radio.firmware[ridge] = 'v1.18.0';
      now = now.add(const Duration(days: 30));
      await polling().pollAll(only: ridge);
      now = now.subtract(const Duration(days: 30));
      radio.log.clear();
      await polling().pollAll(only: ridge);
      expect(radio.log, contains('cmd 01 ver'));
    });
  });
}
