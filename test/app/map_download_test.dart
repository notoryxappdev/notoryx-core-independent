// Downloading map areas: the sums, the rules, stopping, and going on.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/map_download.dart';
import 'package:notoryx_core/app/map_packs.dart';

import 'map_packs_test.dart' show makePack;

class FakeMapKey implements MapKeyStore {
  FakeMapKey(this.key);

  String? key;

  /// Whether the phone can keep a key.
  bool works = true;

  @override
  Future<String?> read() async => key;

  @override
  Future<bool> write(String? key) async {
    if (!works) return false;
    this.key = key;
    return true;
  }
}

/// The start of a PNG, then something of its own.
Uint8List tile(int n) =>
    Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, n % 256, n ~/ 256]);

const MapAreaPlan plan = (
  name: 'Ridge',
  box: (south: 46.5, west: 8.2, north: 46.6, east: 8.4),
  minZoom: 10,
  maxZoom: 13,
  style: MapStyle.outdoors,
);

void main() {
  test('tiles are counted and numbered as the web map does', () {
    // The whole world.
    const world = (south: -85.0, west: -180.0, north: 85.0, east: 180.0);
    expect(tileBlock(world, 3), (z: 3, left: 0, right: 7, top: 0, bottom: 7));
    // The worked example on the map project's wiki: Tokyo's tile at zoom 18.
    const tokyo = (
      south: 35.6590699,
      west: 139.7006793,
      north: 35.6590699,
      east: 139.7006793,
    );
    expect(tileBlock(tokyo, 18), (
      z: 18,
      left: 232798,
      right: 232798,
      top: 103246,
      bottom: 103246,
    ));
    final all = tilesOf(plan).toList();
    expect(all, hasLength(countTiles(plan)));
    expect(all.toSet(), hasLength(all.length));
    expect(all.first.z, 10);
    expect(all.last.z, 13);
  });

  test('what looks like a key', () {
    expect(looksLikeMapKey('0a1b2c3d-1111-2222-3333-444455556666'), isTrue);
    expect(looksLikeMapKey('short'), isFalse);
    expect(looksLikeMapKey('https://maps.test/?key=1'), isFalse);
  });

  group('downloading', () {
    late Directory dir;
    late ProviderContainer container;
    late FakeMapKey key;
    late Future<http.Response> Function(http.Request request) server;
    late List<Uri> asked;
    late List<Duration> waited;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('areas');
      key = FakeMapKey('test-key-0000');
      asked = [];
      waited = [];
      server = (r) async => http.Response.bytes(tile(asked.length), 200);
      container = ProviderContainer(
        overrides: [
          mapAreaDirProvider.overrideWith((ref) async => dir),
          mapKeyStoreProvider.overrideWithValue(key),
          mapAreaPauseProvider.overrideWithValue((d) async => waited.add(d)),
          mapAreaClientProvider.overrideWithValue(
            () => MockClient((request) {
              expect(request.headers['User-Agent'], mapDownloadUserAgent);
              asked.add(request.url);
              return server(request);
            }),
          ),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await dir.delete(recursive: true);
    });

    Future<MapDownloadEnd?> download({String? into}) =>
        container.read(mapDownloadProvider.notifier).download(plan, into: into);

    Future<List<MapArea>> areas() => container.read(mapAreasProvider.future);

    test('every tile is asked for once, with the key, and kept', () async {
      final total = countTiles(plan);
      expect(await download(), MapDownloadEnd.finished);
      expect(asked, hasLength(total));
      expect(asked.toSet(), hasLength(total));
      expect(asked.first.host, 'tiles.stadiamaps.com');
      expect(asked.first.path, matches(RegExp(r'^/tiles/outdoors/10/\d+/')));
      expect(asked.first.queryParameters, {'api_key': 'test-key-0000'});
      final area = (await areas()).single;
      expect(area.plan, plan);
      expect(area.wanted, total);
      expect(area.pack.tileCount, total);
      expect(area.pack.attribution, downloadedMapCredit);
      expect(container.read(mapDownloadProvider), isNull);

      // The map draws from it, and the key isn't in the file.
      final path = '${dir.path}/${area.pack.fileName}';
      final spot = tilesOf(plan).first;
      final provider = MapPackTileProvider(path, NetworkTileProvider());
      final at = TileCoordinates(spot.x, spot.y, spot.z);
      expect(provider.tile(at), isNotNull);
      // Another map going away doesn't stop this one.
      provider.dispose();
      expect(provider.tile(at), isNotNull);
      provider.dispose();
      expect(
        String.fromCharCodes(File(path).readAsBytesSync()),
        isNot(contains('test-key-0000')),
      );
    });

    test('without a key nothing is asked for', () async {
      key.key = null;
      expect(await download(), MapDownloadEnd.badKey);
      expect(asked, isEmpty);
      expect(dir.listSync(), isEmpty);
    });

    test('a refused key stops it at once', () async {
      server = (_) async => http.Response('no', 401);
      expect(await download(), MapDownloadEnd.badKey);
      expect(asked.length, lessThanOrEqualTo(4));
      expect(dir.listSync(), isEmpty);
    });

    test('stopping keeps what came, and going on asks for the rest', () async {
      final total = countTiles(plan);
      server = (_) async {
        if (asked.length == 10) {
          container.read(mapDownloadProvider.notifier).cancel();
        }
        return http.Response.bytes(tile(asked.length), 200);
      };
      expect(await download(), MapDownloadEnd.cancelled);
      final part = (await areas()).single;
      expect(part.pack.tileCount, inInclusiveRange(1, 14));
      expect(part.wanted, total);

      final before = asked.length;
      server = (_) async => http.Response.bytes(tile(asked.length), 200);
      expect(await download(into: part.pack.fileName), MapDownloadEnd.finished);
      expect(asked.length - before, total - part.pack.tileCount);
      final whole = (await areas()).single;
      expect(whole.pack.fileName, part.pack.fileName);
      expect(whole.pack.tileCount, total);
    });

    test('an error page or an oversized answer is not a tile', () async {
      server = (_) async => switch (asked.length) {
        3 => http.Response('<html>', 200),
        5 => http.Response.bytes(Uint8List(maxTileBytes + 1), 200),
        7 => http.Response('', 404),
        _ => http.Response.bytes(tile(asked.length), 200),
      };
      expect(await download(), MapDownloadEnd.someMissing);
      final area = (await areas()).single;
      expect(area.pack.tileCount, area.wanted - 3);
    });

    test('it gives up when nothing comes', () async {
      server = (_) async => throw const SocketException('down');
      expect(await download(), MapDownloadEnd.noConnection);
      expect(asked.length, lessThan(30));
      expect(dir.listSync(), isEmpty);
    });

    test('it waits when told to slow down, but not for ever', () async {
      server = (_) async => asked.length == 1
          ? http.Response('', 429, headers: {'retry-after': '7'})
          : http.Response.bytes(tile(asked.length), 200);
      expect(await download(), MapDownloadEnd.finished);
      expect(waited, [const Duration(seconds: 7)]);

      waited.clear();
      server = (_) async =>
          http.Response('', 429, headers: {'retry-after': '99999'});
      expect(await download(), MapDownloadEnd.limit);
      expect(waited, everyElement(const Duration(seconds: 60)));
      expect(waited, hasLength(lessThanOrEqualTo(5)));
    });

    test('too many tiles are refused before anything is asked', () async {
      final end = await container.read(mapDownloadProvider.notifier).download((
        name: 'All',
        box: (south: -80, west: -180, north: 80, east: 180),
        minZoom: 3,
        maxZoom: 10,
        style: MapStyle.plain,
      ));
      expect(end, MapDownloadEnd.full);
      expect(asked, isEmpty);
    });

    test('other files in the folder are not areas', () async {
      File('${dir.path}/broken.mbtiles').writeAsStringSync('nope');
      makePack(dir, 'plain.mbtiles');
      expect(await areas(), isEmpty);
    });
  });
}
