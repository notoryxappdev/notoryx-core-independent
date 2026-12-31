import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final now = DateTime.utc(2026, 12, 30, 12);
  String key(int n) => n.toRadixString(16).padLeft(2, '0') * 32;

  group('keys', () {
    test('a pasted key may have spaces, colons and dashes', () {
      final hex = key(0xAB);
      expect(parseFleetKey(hex.toUpperCase()), hex);
      expect(
        parseFleetKey('  ${hex.substring(0, 32)} ${hex.substring(32)}'),
        hex,
      );
      final pairs = [for (var i = 0; i < 64; i += 2) hex.substring(i, i + 2)];
      expect(parseFleetKey(pairs.join(':')), hex);
      expect(parseFleetKey(pairs.join('-')), hex);
    });

    test('anything else is not a key', () {
      expect(parseFleetKey(''), isNull);
      expect(parseFleetKey('ab' * 31), isNull);
      expect(parseFleetKey('ab' * 33), isNull);
      expect(parseFleetKey('zz' * 32), isNull);
    });
  });

  group('status', () {
    FleetHealth health({
      Duration? polled = Duration.zero,
      Duration? answered = Duration.zero,
      int? mv = 4000,
      String? firmware,
    }) => FleetHealth(
      polledAt: polled == null ? null : now.subtract(polled),
      answeredAt: answered == null ? null : now.subtract(answered),
      batteryMv: mv,
      firmware: firmware,
    );

    test('goes through the reasons in order', () {
      const newest = [1, 18, 0];
      expect(
        fleetStatus(const FleetHealth(), now, newest: newest),
        FleetStatus.notPolled,
      );
      expect(
        fleetStatus(health(answered: null, mv: 3000), now),
        FleetStatus.quiet,
      );
      expect(
        fleetStatus(
          health(answered: const Duration(hours: 3, minutes: 1), mv: 3000),
          now,
        ),
        FleetStatus.quiet,
      );
      expect(
        fleetStatus(
          health(
            answered: const Duration(hours: 3),
            mv: 3500,
            firmware: 'v1.0',
          ),
          now,
          newest: newest,
        ),
        FleetStatus.lowBattery,
      );
      expect(
        fleetStatus(health(firmware: 'v1.17.9'), now, newest: newest),
        FleetStatus.firmwareBehind,
      );
      expect(
        fleetStatus(health(firmware: 'v1.18.0'), now, newest: newest),
        FleetStatus.healthy,
      );
      expect(fleetStatus(health(), now, newest: newest), FleetStatus.healthy);
      // An answer from the future was noted with a wrong clock.
      expect(
        fleetStatus(health(), now.subtract(const Duration(days: 30))),
        FleetStatus.quiet,
      );
    });

    test('low battery is counted per cell', () {
      expect(fleetBatteryLow(3.59), isTrue);
      expect(fleetBatteryLow(3.6), isFalse);
      expect(fleetBatteryLow(4.2), isFalse);
      expect(fleetCells(7.4), 2);
      expect(fleetBatteryLow(7.1), isTrue);
      expect(fleetBatteryLow(7.4), isFalse);
      expect(fleetCells(12.3), 3);
      // No reading at all is not a low battery.
      expect(fleetStatus(health(mv: 0), now), FleetStatus.healthy);
      expect(fleetStatus(health(mv: null), now), FleetStatus.healthy);
    });

    test('a version with a number too long to read is no version', () {
      expect(firmwareNumbers('v99999999999999999999.1'), isNull);
      expect(firmwareNumbers('v1.99999999999999999999'), isNull);
    });

    test('firmware versions compare by their numbers', () {
      expect(firmwareNumbers('v1.18.0 (Build: 13 Dec 2026)'), [1, 18, 0]);
      expect(firmwareNumbers('custom'), isNull);
      expect(compareFirmware([1, 9], [1, 10]), lessThan(0));
      expect(compareFirmware([1, 10, 0], [1, 10]), 0);
      expect(compareFirmware([2], [1, 99]), greaterThan(0));
      expect(
        newestFirmware([
          FleetRepeater(
            key: key(1),
            name: 'a',
            health: health(firmware: 'v1.9.1'),
          ),
          FleetRepeater(
            key: key(2),
            name: 'b',
            health: health(firmware: 'v1.10.0'),
          ),
          FleetRepeater(key: key(3), name: 'c'),
        ]),
        [1, 10, 0],
      );
      expect(newestFirmware(const []), isNull);
    });
  });

  group('sorting', () {
    final quiet = FleetRepeater(
      key: key(1),
      name: 'Summit',
      health: FleetHealth(polledAt: now),
    );
    final low = FleetRepeater(
      key: key(2),
      name: 'Ridge Relay',
      health: FleetHealth(
        polledAt: now,
        answeredAt: now.subtract(const Duration(minutes: 5)),
        batteryMv: 3400,
      ),
    );
    final fine = FleetRepeater(
      key: key(3),
      name: 'Creek',
      health: FleetHealth(
        polledAt: now,
        answeredAt: now.subtract(const Duration(minutes: 30)),
        batteryMv: 4100,
      ),
    );
    final fresh = FleetRepeater(key: key(4), name: 'Barn');
    final all = [fine, fresh, low, quiet];
    List<String> names(FleetSort sort) => [
      for (final r in sortFleet(all, sort, now)) r.name,
    ];

    test('by status puts trouble first', () {
      expect(names(FleetSort.status), [
        'Summit',
        'Ridge Relay',
        'Barn',
        'Creek',
      ]);
    });

    test('by name, battery and last heard', () {
      expect(names(FleetSort.name), ['Barn', 'Creek', 'Ridge Relay', 'Summit']);
      expect(names(FleetSort.battery), [
        'Ridge Relay',
        'Creek',
        'Barn',
        'Summit',
      ]);
      expect(names(FleetSort.lastHeard), [
        'Ridge Relay',
        'Creek',
        'Barn',
        'Summit',
      ]);
    });

    test('a repeater without a name shows the start of its key', () {
      expect(FleetRepeater(key: key(0xAB), name: '').label, 'ABABABABABAB');
    });
  });

  group('store', () {
    late MeshDatabase db;
    late FleetStore fleet;

    setUp(() {
      db = MeshDatabase.inMemory();
      fleet = FleetStore(MeshStore(db));
    });
    tearDown(() => db.close());

    test(
      'adds, keeps what was reported, and removes with the history',
      () async {
        await fleet.add(key(1).toUpperCase(), name: '  Ridge Relay ');
        await fleet.add(key(2));
        var list = await fleet.load();
        expect([for (final r in list) r.name], ['Ridge Relay', '']);
        expect(list.first.key, key(1));

        final health = FleetHealth(
          polledAt: now,
          answeredAt: now,
          batteryMv: 4012,
          noiseFloor: -113,
          snr: 7.25,
          upSeconds: 3600,
          firmware: 'v1.18.0',
          firmwareAt: now,
          neighbours: 4,
          neighboursAt: now,
          failure: FleetFailure.noAnswer,
        );
        await fleet.saveHealth(key(1), health);
        await fleet.addPoint(key(1), (
          at: now,
          batteryMv: 4012,
          noiseFloor: -113,
        ), fleetSize: 2);
        list = await fleet.load();
        final h = list.first.health;
        expect(h.polledAt, now.toLocal());
        expect(h.batteryMv, 4012);
        expect(h.noiseFloor, -113);
        expect(h.snr, 7.25);
        expect(h.upSeconds, 3600);
        expect(h.firmware, 'v1.18.0');
        expect(h.neighbours, 4);
        expect(h.failure, FleetFailure.noAnswer);
        expect(list.last.health.polledAt, isNull);
        expect(await fleet.history(key(1)), hasLength(1));

        await fleet.remove(key(1));
        expect([for (final r in await fleet.load()) r.key], [key(2)]);
        expect(await fleet.history(key(1)), isEmpty);
        // Reported after it was removed: not brought back.
        await fleet.saveHealth(key(1), health);
        expect(await fleet.load(), hasLength(1));
      },
    );

    test('says why a repeater can\u2019t be added', () async {
      await expectLater(fleet.add('nope'), throwsA(FleetAddProblem.badKey));
      await fleet.add(key(1));
      await expectLater(fleet.add(key(1)), throwsA(FleetAddProblem.listed));
      for (var i = 2; i <= fleetMax; i++) {
        await fleet.add(key(i));
      }
      expect(await fleet.load(), hasLength(fleetMax));
      await expectLater(fleet.add(key(200)), throwsA(FleetAddProblem.full));
      // A full list still says a listed key is listed.
      await expectLater(fleet.add(key(5)), throwsA(FleetAddProblem.listed));
    });

    test('a poll that ends after the removal brings no history back', () async {
      await fleet.add(key(1));
      await fleet.add(key(2));
      await fleet.remove(key(1));
      for (final k in [key(1), key(2)]) {
        await fleet.addPoint(k, (
          at: now,
          batteryMv: 4000,
          noiseFloor: -110,
        ), fleetSize: 2);
      }
      expect(await fleet.history(key(1)), isEmpty);
      expect(await fleet.history(key(2)), hasLength(1));
    });

    test('history drops what is older than 90 days or over the cap', () async {
      await fleet.add(key(1));
      await fleet.addPoint(key(1), (
        at: now.subtract(const Duration(days: 91)),
        batteryMv: 1,
        noiseFloor: -1,
      ), fleetSize: 1);
      await fleet.addPoint(key(1), (
        at: now.subtract(const Duration(days: 89)),
        batteryMv: 2,
        noiseFloor: -2,
      ), fleetSize: 1);
      await fleet.addPoint(key(1), (
        at: now,
        batteryMv: 3,
        noiseFloor: -3,
      ), fleetSize: 1);
      expect(
        [for (final p in await fleet.history(key(1))) p.batteryMv],
        [2, 3],
      );

      expect(fleetHistoryCap(1), fleetHistoryMax);
      expect(fleetHistoryCap(24), fleetHistoryMax);
      expect(fleetHistoryCap(fleetMax), 750);
      expect(
        fleetHistoryCap(fleetMax) * fleetMax,
        lessThanOrEqualTo(fleetHistoryTotal),
      );
      // A cap of one keeps only the newest.
      await fleet.addPoint(key(1), (
        at: now.add(const Duration(minutes: 1)),
        batteryMv: 4,
        noiseFloor: -4,
      ), fleetSize: fleetHistoryTotal);
      expect([for (final p in await fleet.history(key(1))) p.batteryMv], [4]);
    });

    test('a damaged list reads as empty', () async {
      final store = MeshStore(db);
      await store.saveSetting('fleet_v1:list', '{not json');
      expect(await fleet.load(), isEmpty);
      await store.saveSetting('fleet_v1:list', '[{"k":"short","n":"x"},7]');
      expect(await fleet.load(), isEmpty);
      await store.saveSetting('fleet_v1:h:${key(1)}', '[[1,2],"x",[1,2,3]]');
      expect(await fleet.history(key(1)), hasLength(1));
    });
  });
}
