import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_report.dart';
import 'package:notoryx_core/app/server_history.dart';
import 'package:notoryx_core/data/data.dart';

ServerCheck _check(
  DateTime at, {
  int battery = 4000,
  int noise = -110,
  int errors = 0,
  int up = 0,
  int rssi = -80,
  double snr = 5,
}) => (
  at: at,
  batteryMv: battery,
  rssi: rssi,
  snr: snr,
  noiseFloor: noise,
  errors: errors,
  upSeconds: up,
);

void main() {
  final day1 = DateTime.utc(2026, 12, 1, 8);
  final now = DateTime.utc(2026, 12, 30);

  group('report', () {
    test('nothing kept gives an empty report', () {
      final r = repeaterReport(const [], const {}, now);
      expect((r.checks, r.days, r.restarts, r.longestUpSeconds), (0, 0, 0, 0));
      expect(
        (r.batteryNow, r.batteryLowest, r.batteryPerWeek),
        (null, null, null),
      );
      expect((r.noiseAverage, r.noiseWorst, r.newErrors), (null, null, 0));
      expect((r.neighbours, r.newNeighbours, r.quietNeighbours), (0, 0, 0));
    });

    test('checks, days covered, restarts and longest time up', () {
      final r = repeaterReport(
        [
          // Out of order on purpose.
          _check(day1.add(const Duration(days: 2)), up: 500),
          _check(day1, up: 1000),
          _check(day1.add(const Duration(days: 1)), up: 90000),
          _check(day1.add(const Duration(days: 2, hours: 20)), up: 100),
        ],
        const {},
        now,
      );
      expect(r.checks, 4);
      expect(r.days, 3);
      expect(r.restarts, 2);
      expect(r.longestUpSeconds, 90000);
    });

    test('one check covers one day', () {
      final r = repeaterReport([_check(day1, up: 5)], const {}, now);
      expect((r.checks, r.days, r.restarts), (1, 1, 0));
      expect(r.batteryPerWeek, isNull);
    });

    test('battery now, lowest, and change per week', () {
      final r = repeaterReport(
        [
          _check(day1, battery: 4200),
          _check(day1.add(const Duration(days: 7)), battery: 3700),
          _check(day1.add(const Duration(days: 14)), battery: 4000),
        ],
        const {},
        now,
      );
      expect(r.batteryNow, 4000);
      expect(r.batteryLowest, 3700);
      expect(r.batteryPerWeek, closeTo(-100, 0.001));
    });

    test('the weekly change needs a day between first and last', () {
      final short = repeaterReport(
        [
          _check(day1, battery: 4200),
          _check(day1.add(const Duration(hours: 23)), battery: 4100),
        ],
        const {},
        now,
      );
      expect(short.batteryPerWeek, isNull);
      final enough = repeaterReport(
        [
          _check(day1, battery: 4200),
          _check(day1.add(const Duration(days: 1)), battery: 4100),
        ],
        const {},
        now,
      );
      expect(enough.batteryPerWeek, closeTo(-700, 0.001));
    });

    test('a board that cannot measure its battery is left out', () {
      final r = repeaterReport(
        [
          _check(day1, battery: 0),
          _check(day1.add(const Duration(days: 2)), battery: 0),
        ],
        const {},
        now,
      );
      expect(
        (r.batteryNow, r.batteryLowest, r.batteryPerWeek),
        (null, null, null),
      );
    });

    test('noise floor: the average, and the highest as the worst', () {
      final r = repeaterReport(
        [
          _check(day1, noise: -120),
          _check(day1.add(const Duration(hours: 1)), noise: -100),
          _check(day1.add(const Duration(hours: 2)), noise: -110),
        ],
        const {},
        now,
      );
      expect(r.noiseAverage, closeTo(-110, 0.001));
      expect(r.noiseWorst, -100);
    });

    test('new errors add up across restarts', () {
      final r = repeaterReport(
        [
          _check(day1, errors: 10, up: 100),
          _check(day1.add(const Duration(hours: 1)), errors: 14, up: 3700),
          // Restarted: its count began again.
          _check(day1.add(const Duration(hours: 2)), errors: 3, up: 60),
          _check(day1.add(const Duration(hours: 3)), errors: 3, up: 3660),
          _check(day1.add(const Duration(hours: 4)), errors: 8, up: 7260),
        ],
        const {},
        now,
      );
      expect(r.newErrors, 4 + 3 + 0 + 5);
      expect(r.restarts, 1);
    });

    test('neighbours: heard, new this week, quiet this week', () {
      final r = repeaterReport(const [], {
        'aa': (
          first: now.subtract(const Duration(days: 20)),
          last: now.subtract(const Duration(hours: 1)),
        ),
        'bb': (
          first: now.subtract(const Duration(days: 2)),
          last: now.subtract(const Duration(days: 1)),
        ),
        'cc': (
          first: now.subtract(const Duration(days: 20)),
          last: now.subtract(const Duration(days: 8)),
        ),
        'dd': (
          first: now.subtract(const Duration(days: 7)),
          last: now.subtract(const Duration(days: 7)),
        ),
      }, now);
      expect(r.neighbours, 4);
      expect(r.newNeighbours, 1);
      expect(r.quietNeighbours, 2);
    });
  });

  test('CSV has UTC times and one line per check, oldest first', () {
    final local = DateTime.fromMillisecondsSinceEpoch(
      DateTime.utc(2026, 12, 2, 9, 30).millisecondsSinceEpoch,
    );
    final csv = reportCsv([
      _check(
        local,
        battery: 3987,
        rssi: -91,
        snr: -2.25,
        noise: -113,
        errors: 2,
        up: 77,
      ),
      _check(day1, battery: 4100, up: 5),
    ]);
    expect(const LineSplitter().convert(csv), [
      'time_utc,battery_v,rssi_dbm,snr_db,noise_floor_dbm,errors,uptime_s',
      '2026-12-01T08:00:00.000Z,4.100,-80,5.00,-110,0,5',
      '2026-12-02T09:30:00.000Z,3.987,-91,-2.25,-113,2,77',
    ]);
    expect(reportCsv(const []).trim(), contains('time_utc'));
  });

  test('file names are safe everywhere', () {
    expect(reportFileName('Ridge Relay #2'), 'Ridge-Relay-2-checks.csv');
    expect(reportFileName('///'), 'repeater-checks.csv');
  });

  test('short lengths of time', () {
    expect(spanText(40), '40 s');
    expect(spanText(150), '2 min');
    expect(spanText(7500), '2 h 5 min');
    expect(spanText(90061), '1 d 1 h');
  });

  group('kept on the phone', () {
    late MeshDatabase db;
    late MeshStore store;
    setUp(() {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
    });
    tearDown(() => db.close());

    test('neighbours keep when first and last heard', () async {
      expect(await loadNeighboursSeen(store, 'r', 'n'), isEmpty);
      final first = DateTime.utc(2026, 12, 10, 12);
      await keepNeighboursSeen(store, 'r', 'n', [
        (prefix: 'aa', secondsAgo: 60),
        (prefix: 'bb', secondsAgo: 3600),
      ], first);
      final later = first.add(const Duration(days: 3));
      await keepNeighboursSeen(store, 'r', 'n', [
        (prefix: 'aa', secondsAgo: 10),
        (prefix: 'cc', secondsAgo: 0),
      ], later);
      final seen = await loadNeighboursSeen(store, 'r', 'n');
      expect(seen.keys, unorderedEquals(['aa', 'bb', 'cc']));
      expect(seen['aa']!.first.toUtc(), first);
      expect(
        seen['aa']!.last.toUtc(),
        later.subtract(const Duration(seconds: 10)),
      );
      expect(
        seen['bb']!.last.toUtc(),
        first.subtract(const Duration(hours: 1)),
      );
      expect(seen['cc']!.first.toUtc(), later);
      expect(await loadNeighboursSeen(store, 'r', 'other'), isEmpty);
    });

    test('an older list does not move a neighbour back in time', () async {
      final at = DateTime.utc(2026, 12, 10, 12);
      await keepNeighboursSeen(store, 'r', 'n', [
        (prefix: 'aa', secondsAgo: 5),
      ], at);
      await keepNeighboursSeen(store, 'r', 'n', [
        (prefix: 'aa', secondsAgo: 9000),
      ], at.add(const Duration(minutes: 1)));
      final seen = await loadNeighboursSeen(store, 'r', 'n');
      expect(seen['aa']!.last.toUtc(), at.subtract(const Duration(seconds: 5)));
    });

    test('neighbours silent for 30 days go, and the list is capped', () async {
      final at = DateTime.utc(2026, 11, 1);
      await keepNeighboursSeen(store, 'r', 'n', [
        (prefix: 'old', secondsAgo: 0),
      ], at);
      final later = at.add(const Duration(days: 31));
      await keepNeighboursSeen(store, 'r', 'n', [
        for (var i = 0; i < reportNeighboursMax + 5; i++)
          (prefix: 'n$i', secondsAgo: i),
      ], later);
      final seen = await loadNeighboursSeen(store, 'r', 'n');
      expect(seen.containsKey('old'), isFalse);
      expect(seen, hasLength(reportNeighboursMax));
      expect(seen.containsKey('n0'), isTrue);
      expect(seen.containsKey('n${reportNeighboursMax + 4}'), isFalse);
    });

    test('damaged history reads as none', () async {
      await store.saveSetting('rcard_neighbours_v1:r:n', '{broken');
      expect(await loadNeighboursSeen(store, 'r', 'n'), isEmpty);
      await store.saveSetting('rcard_neighbours_v1:r:n', '{"aa":[1],"bb":"x"}');
      expect(await loadNeighboursSeen(store, 'r', 'n'), isEmpty);
    });

    test('only so many repeaters keep a history', () async {
      final start = DateTime.utc(2026, 12, 1);
      for (var i = 0; i < reportRepeatersMax + 2; i++) {
        await store.saveSetting('server_status_v1:r:node$i', '[]');
        await store.saveSetting('rcard_neighbours_v1:r:node$i', '{}');
        await noteRepeaterChecked(
          store,
          'r',
          'node$i',
          start.add(Duration(minutes: i)),
        );
      }
      expect(await store.setting('server_status_v1:r:node0'), isNull);
      expect(await store.setting('rcard_neighbours_v1:r:node1'), isNull);
      expect(await store.setting('server_status_v1:r:node2'), '[]');
      // Checking an old one again keeps it.
      await noteRepeaterChecked(
        store,
        'r',
        'node2',
        start.add(const Duration(days: 1)),
      );
      await store.saveSetting('server_status_v1:r:fresh', '[]');
      await noteRepeaterChecked(
        store,
        'r',
        'fresh',
        start.add(const Duration(days: 2)),
      );
      expect(await store.setting('server_status_v1:r:node2'), '[]');
      expect(await store.setting('server_status_v1:r:node3'), isNull);
      final index = jsonDecode((await store.setting('rcard_index_v1'))!) as Map;
      expect(index, hasLength(reportRepeatersMax));
    });

    test('status history holds 500 checks over 30 days', () {
      expect(serverHistoryMax, 500);
      expect(serverHistoryKeep, const Duration(days: 30));
    });
  });
}
