import 'dart:async';
import 'dart:io' show HttpStatus;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:notoryx_core/app/map_cache.dart';

const _url = 'https://tiles.test/3/1/2.png';

/// Saved tiles in memory, with every save kept for checking.
class _Saved implements MapCachingProvider {
  final tiles = <String, CachedMapTile>{};
  final puts = <({String url, CachedMapTileMetadata metadata, bool bytes})>[];

  @override
  bool get isSupported => true;

  @override
  Future<CachedMapTile?> getTile(String url) async => tiles[url];

  @override
  Future<void> putTile({
    required String url,
    required CachedMapTileMetadata metadata,
    Uint8List? bytes,
  }) async {
    puts.add((url: url, metadata: metadata, bytes: bytes != null));
  }
}

CachedMapTile _staleTile() => (
  bytes: TileProvider.transparentImage,
  metadata: CachedMapTileMetadata(
    staleAt: DateTime.timestamp().subtract(const Duration(days: 60)),
    lastModified: null,
    etag: '"old"',
  ),
);

final _noSignal = MockClient(
  (_) async => throw ClientException('Failed host lookup'),
);

/// Loads one tile the way the map does. True if it drew, false if it
/// failed.
Future<bool> _load(WidgetTester tester, MapCachingProvider cache, Client c) =>
    tester
        .runAsync(() async {
          final provider = NetworkTileProvider(
            cachingProvider: cache,
            httpClient: c,
          );
          final image = provider.getImageWithCancelLoadingSupport(
            const TileCoordinates(1, 2, 3),
            TileLayer(urlTemplate: 'https://tiles.test/{z}/{x}/{y}.png'),
            Completer<void>().future, // Never called off.
          );
          final done = Completer<bool>();
          final stream = image.resolve(ImageConfiguration.empty);
          final listener = ImageStreamListener(
            (_, _) => done.complete(true),
            onError: (_, _) => done.complete(false),
          );
          stream.addListener(listener);
          final drew = await done.future.timeout(const Duration(seconds: 5));
          stream.removeListener(listener);
          PaintingBinding.instance.imageCache
            ..clear()
            ..clearLiveImages();
          return drew;
        })
        .then((v) => v!);

void main() {
  testWidgets('without the fallback, an old saved tile goes blank offline', (
    tester,
  ) async {
    final saved = _Saved()..tiles[_url] = _staleTile();
    expect(await _load(tester, saved, _noSignal), isFalse);
  });

  testWidgets('offline, an old saved tile is still drawn and stays stale', (
    tester,
  ) async {
    final saved = _Saved()..tiles[_url] = _staleTile();
    final drew = await _load(
      tester,
      KeepStaleTiles(saved),
      OfflineTileClient(saved, _noSignal),
    );
    expect(drew, isTrue);
    expect(saved.puts, isEmpty); // Checked again once there is signal.
  });

  testWidgets('offline, a tile never saved still fails', (tester) async {
    final saved = _Saved();
    final drew = await _load(
      tester,
      KeepStaleTiles(saved),
      OfflineTileClient(saved, _noSignal),
    );
    expect(drew, isFalse);
  });

  testWidgets('online, a real "not modified" still refreshes the tile', (
    tester,
  ) async {
    final saved = _Saved()..tiles[_url] = _staleTile();
    final server = MockClient(
      (_) async =>
          Response('', HttpStatus.notModified, headers: {'etag': '"old"'}),
    );
    final drew = await _load(
      tester,
      KeepStaleTiles(saved),
      OfflineTileClient(saved, server),
    );
    expect(drew, isTrue);
    expect(saved.puts.single.metadata.etag, '"old"');
    expect(saved.puts.single.bytes, isFalse);
  });

  test('a tile request that is called off is not answered from saved', () {
    final saved = _Saved()..tiles[_url] = _staleTile();
    final client = OfflineTileClient(
      saved,
      MockClient((_) async => throw RequestAbortedException(Uri.parse(_url))),
    );
    expect(
      client.get(Uri.parse(_url)),
      throwsA(isA<RequestAbortedException>()),
    );
  });
}
