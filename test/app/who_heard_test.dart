import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/analyzer_server.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/observer_reach.dart';
import 'package:notoryx_core/app/who_heard.dart';
import 'package:notoryx_core/data/data.dart';

const _id = '00112233aabbccdd';

Map<String, Object?> _trace(
  String key, {
  String? name,
  Object? snr,
  Object? path,
}) => {
  'observer': key,
  'observer_name': name,
  'snr': snr,
  'rssi': -90,
  'time': '2026-01-01T00:00:00Z',
  'path_json': path,
};

void main() {
  test('each station once, with its best signal, best first', () {
    final stations = readTraces({
      'traces': [
        _trace('AA', name: 'Ridge', snr: -4, path: '["a1","b2"]'),
        _trace('aa', name: 'Ridge', snr: 3.5, path: '["a1"]'),
        _trace('BB', name: 'Barn\n\u202Eevil', snr: 6, path: '[]'),
        _trace('ccccccccccccdd', snr: 'loud', path: 'nonsense'),
        _trace('', name: ''),
        'junk',
        7,
      ],
    })!;
    expect(stations.map((s) => s.name).toList(), [
      isNot(contains('\n')),
      'Ridge',
      'CCCCCCCC',
    ]);
    expect(stations.map((s) => s.hops), [0, 1, null]);
    expect(stations.map((s) => s.snr), [6, 3.5, null]);
    final heard = HeardByStations(stations);
    expect((heard.mostHops, heard.bestSnr), (1, 6));
  });

  test('a hostile answer stays small', () {
    final stations = readTraces({
      'traces': [
        for (var i = 0; i < 5000; i++)
          _trace('k$i', name: 'x' * 9999, snr: 1e300, path: '[' * 9999),
      ],
    })!;
    expect(stations, hasLength(whoHeardMaxStations));
    expect(stations.first.name.length, lessThanOrEqualTo(33));
    expect(stations.first.snr, isNull);
    for (final junk in [
      null,
      1,
      'x',
      <Object>[],
      {'traces': 'x'},
    ]) {
      expect(readTraces(junk), isNull);
    }
  });

  group('asking', () {
    late MeshDatabase db;
    late ProviderContainer container;
    late List<http.Request> asked;
    late http.Response Function() reply;

    setUp(() {
      db = MeshDatabase.inMemory();
      asked = [];
      reply = () => http.Response('{"traces":[]}', 200);
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          analyzerClientProvider.overrideWithValue(
            () => MockClient((r) async {
              asked.add(r);
              return reply();
            }),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
    });

    Future<WhoHeard> ask([String id = _id]) =>
        container.read(whoHeardProvider).ask(defaultReachServer, id);

    test('sends the ID and nothing else', () async {
      expect(await ask(), isA<HeardByNobody>());
      final r = asked.single;
      expect('${r.url}', '$defaultReachServer/api/traces/$_id');
      expect((r.method, r.body), ('GET', ''));
      expect(r.headers.keys, ['accept']);
    });

    test('tells the answers apart', () async {
      reply = () => http.Response(
        jsonEncode({
          'traces': [_trace('AA', name: 'Ridge', snr: 1, path: '[]')],
        }),
        200,
      );
      expect((await ask() as HeardByStations).stations, hasLength(1));
      reply = () => http.Response('', 404);
      expect(await ask(), isA<HeardByNobody>());
      reply = () => http.Response('', 429);
      expect((await ask() as WhoHeardFailed).tooMany, isTrue);
      for (final bad in [
        http.Response('', 500),
        http.Response('<html>', 200),
        http.Response('[]', 200),
        http.Response(' ' * (2 * 1024 * 1024), 200),
      ]) {
        reply = () => bad;
        expect((await ask() as WhoHeardFailed).tooMany, isFalse);
      }
      reply = () => throw http.ClientException('no way there');
      expect(await ask(), isA<WhoHeardFailed>());
    });

    test('sends nothing under the cover, or for a strange ID', () async {
      expect(await ask('../nodes'), isA<WhoHeardFailed>());
      container.read(coverModeProvider.notifier).raise();
      expect(await ask(), isA<WhoHeardFailed>());
      expect(asked, isEmpty);
    });

    test('a yes counts for one server', () async {
      final asker = container.read(whoHeardProvider);
      expect(await asker.agreed(defaultReachServer), isFalse);
      await asker.agree(defaultReachServer);
      expect(await asker.agreed(defaultReachServer), isTrue);
      expect(await asker.agreed('https://other.example.org'), isFalse);
    });
  });
}
