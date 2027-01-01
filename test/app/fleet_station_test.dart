// The history fetched from the person's own station: its address, what it
// answers, and keeping it. The server is made up.
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/fleet_station.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';

final _now = DateTime(2026, 12, 30, 12);
final _ridge = '01' * 32, _creek = '02' * 32, _barn = '03' * 32;

int _ago(Duration d) => _now.subtract(d).millisecondsSinceEpoch ~/ 1000;

Map<String, Object?> _row(
  Duration ago, {
  Object? ok = true,
  Object? mv = 4012,
}) => {
  'polled_at': _ago(ago),
  'ok': ok,
  'error': null,
  'battery_mv': mv,
  'noise_floor': -112,
  'last_rssi': -90,
  'last_snr': 7.5,
  'uptime_s': 90000,
  'firmware': 'v1.9.0',
  'neighbours': [1, 2, 3],
};

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('the address', () {
    test('gets the usual port only when it names none', () {
      String? read(String s) => parseStation(s)?.toString();
      expect(read(' station.local '), 'http://station.local:8484');
      expect(read('192.168.1.20:9000'), 'http://192.168.1.20:9000');
      expect(parseStation('http://192.168.1.20:80')!.port, 80);
      expect(read('[fe80::1]'), 'http://[fe80::1]:8484');
      expect(parseStation('https://example.org/ops/')!.port, 443);
      expect(parseStation('https://example.org/ops/')!.path, '/ops');
    });

    test('is refused with a password, a question or another scheme', () {
      for (final bad in [
        '',
        'two words',
        'ftp://station.local',
        'http://sam:secret@station.local',
        'station.local/?a=1',
        'station.local:99999x',
      ]) {
        expect(parseStation(bad), isNull, reason: bad);
      }
    });

    test('is in the open only as http outside the own network', () {
      bool open(String s) => stationInTheOpen(parseStation(s)!);
      expect(open('203.0.113.9'), isTrue);
      expect(open('ops.example.org'), isTrue);
      expect(open('https://ops.example.org'), isFalse);
      expect(open('10.0.0.4'), isFalse);
      expect(open('station.local'), isFalse);
      expect(open('station'), isFalse);
    });
  });

  group('an answer', () {
    test('of readings drops failed polls, odd times and odd values', () {
      final h = readStationHistory([
        _row(const Duration(hours: 1)),
        _row(const Duration(hours: 3), mv: 'full'),
        _row(const Duration(hours: 2), ok: false),
        _row(const Duration(days: -3)),
        {'polled_at': 'now', 'ok': true},
        'x',
      ], _now)!;
      expect(h.readings, hasLength(2));
      expect(h.readings.first.batteryMv, isNull);
      expect(h.readings.last.batteryMv, 4012);
      expect(h.readings.last.neighbours, 3);
      expect(h.firmware, 'v1.9.0');
      expect(readStationHistory('hello', _now), isNull);
    });

    test('of repeaters needs real keys', () {
      final list = readStationFleet([
        {'id': 4, 'public_key': _ridge.toUpperCase(), 'name': 'Ridge\nRelay'},
        {'id': 5, 'public_key': 'abc', 'name': 'Short'},
        {'public_key': _creek},
      ])!;
      expect(list.single, (id: '4', key: _ridge, name: 'Ridge Relay'));
      expect(readStationFleet([]), isEmpty);
      expect(
        readStationFleet([
          {'a': 1},
        ]),
        isNull,
      );
    });
  });

  group('fetching', () {
    late MeshDatabase db;
    late ProviderContainer container;
    late FleetStore fleet;
    late List<http.Request> asked;
    late FutureOr<http.Response> Function(http.Request) server;
    final station = parseStation('station.local')!;

    http.Response usual(http.Request r) => http.Response(
      jsonEncode(
        r.url.path == '/api/fleet'
            ? [
                {'id': 1, 'public_key': _ridge, 'name': 'Ridge Relay'},
                {'id': 2, 'public_key': _creek, 'name': 'Creek'},
                {'id': 3, 'public_key': _barn, 'name': 'Barn'},
              ]
            : [_row(const Duration(hours: 1)), _row(const Duration(hours: 2))],
      ),
      200,
    );

    setUp(() async {
      db = MeshDatabase.inMemory();
      asked = [];
      server = usual;
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          safetyClockProvider.overrideWithValue(() => _now),
          stationClientProvider.overrideWithValue(
            () => MockClient((r) async {
              asked.add(r);
              return server(r);
            }),
          ),
        ],
      );
      container.listen(stationFetchProvider, (_, _) {});
      fleet = container.read(fleetStoreProvider);
      await fleet.add(_ridge, name: 'Ridge Relay');
      await fleet.add(_creek, name: 'Creek');
    });
    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<StationFetchState> fetch() async {
      await container.read(stationFetchProvider.notifier).fetch(station);
      return container.read(stationFetchProvider);
    }

    Future<StationRecord> kept(String key) =>
        container.read(stationStoreProvider).watch(key).first;

    test('asks only for those on the list, and only reads', () async {
      final state = await fetch();
      expect(state.problem, isNull);
      expect(state.added, {_ridge: 2, _creek: 2});
      expect(state.others.single.key, _barn);
      expect(
        [for (final r in asked) '${r.method} ${r.url}'],
        [
          'GET http://station.local:8484/api/fleet',
          'GET http://station.local:8484/api/fleet/1/history?days=7',
          'GET http://station.local:8484/api/fleet/2/history?days=7',
        ],
      );
      expect(asked.every((r) => r.body.isEmpty), isTrue);
      final record = await kept(_ridge);
      expect(record.station, 'station.local:8484');
      expect(record.readings.map((r) => r.snr), [7.5, 7.5]);
      // Kept apart from what this phone's radio heard.
      expect(await fleet.history(_ridge), isEmpty);
    });

    test('skips readings that are there already', () async {
      await fetch();
      expect((await fetch()).added, {_ridge: 0, _creek: 0});
      expect((await kept(_ridge)).readings, hasLength(2));
    });

    test('says when the station wants a sign in', () async {
      for (final answer in [
        http.Response('', 401),
        http.Response('', 302, headers: {'location': '/login?next=/'}),
        http.Response('<form><input type="password"></form>', 200),
      ]) {
        server = (_) => answer;
        expect((await fetch()).problem, StationProblem.signIn);
      }
    });

    test('tells other trouble apart', () async {
      server = (_) => http.Response('', 301, headers: {'location': '/new'});
      expect((await fetch()).problem, StationProblem.notStation);
      server = (_) => http.Response('<html>', 200);
      expect((await fetch()).problem, StationProblem.notStation);
      server = (_) => throw http.ClientException('no');
      expect((await fetch()).problem, StationProblem.noAnswer);
      server = (_) => http.Response(' ' * (stationListMaxBytes + 1), 200);
      expect((await fetch()).problem, StationProblem.tooBig);
    });

    test('a page is only searched for a sign in at its start', () async {
      // An answer that says it, but isn't a page.
      server = (_) => http.Response('{"a":"<input type=password>"}', 200);
      expect((await fetch()).problem, StationProblem.notStation);
      server = (_) =>
          http.Response('<html>${' ' * 70000}<input type=password>', 200);
      expect((await fetch()).problem, StationProblem.notStation);
      // Made to keep a phone busy.
      server = (_) => http.Response('<input ' * 140000, 200);
      final watch = Stopwatch()..start();
      expect((await fetch()).problem, StationProblem.notStation);
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('one odd history does not stop the others', () async {
      server = (r) =>
          r.url.path.contains('/1/') ? http.Response('{}', 200) : usual(r);
      final state = await fetch();
      expect(state.failed, {_ridge});
      expect(state.added, {_creek: 2});
    });

    test(
      'a station repeater can be added, and removing one forgets it',
      () async {
        final state = await fetch();
        await container
            .read(stationFetchProvider.notifier)
            .addToFleet(state.others.single);
        expect(container.read(stationFetchProvider).others, isEmpty);
        expect((await fleet.load()).map((r) => r.key), contains(_barn));
        await fleet.remove(_ridge);
        expect((await kept(_ridge)).readings, isEmpty);
      },
    );

    test('the cover stops it and nothing is asked under it', () async {
      final gate = Completer<http.Response>();
      server = (r) => r.url.path == '/api/fleet' ? usual(r) : gate.future;
      final running = container
          .read(stationFetchProvider.notifier)
          .fetch(station);
      while (asked.length < 2) {
        await pumpEventQueue();
      }
      container.read(coverModeProvider.notifier).raise();
      await running;
      final state = container.read(stationFetchProvider);
      expect(state.running, isFalse);
      expect(state.others, isEmpty);
      expect((await kept(_ridge)).readings, isEmpty);
      asked.clear();
      await fetch();
      expect(asked, isEmpty);
    });
  });
}
