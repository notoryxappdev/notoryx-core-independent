import 'dart:io' show HttpHeaders, HttpStatus, SocketException;
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart';
import 'package:http/retry.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'picture_check.dart';

/// How long a map tile is used before asking the server whether it changed.
/// Longer than the tile server's own headers so places you've looked at
/// load without asking. With no signal, an older saved tile is still shown:
/// see [OfflineTileClient].
const mapTileFreshFor = Duration(days: 30);

/// Room the saved map tiles may take.
const mapCacheBytes = 500 * 1000 * 1000;

/// Map tiles saved in the app's own storage, which the system doesn't clear
/// to free space the way it clears cache folders.
final mapCacheProvider = FutureProvider<MapCachingProvider>((ref) async {
  final dir = await getApplicationSupportDirectory();
  return KeepStaleTiles(
    BuiltInMapCachingProvider.getOrCreateInstance(
      cacheDirectory: p.join(dir.path, 'map_tiles'),
      maxCacheSize: mapCacheBytes,
      overrideFreshAge: mapTileFreshFor,
    ),
  );
});

/// The ETag on the stand-in reply [OfflineTileClient] gives. Nothing from a
/// real server carries it.
const offlineTileEtag = '"notoryx-offline-saved-tile"';

/// Fetches map tiles, and when the network fails for a tile that is saved,
/// answers "not modified" so the saved tile is shown, however old.
///
/// flutter_map asks the server about any saved tile past its fresh age, and
/// draws nothing if that request fails. With no signal, places you looked
/// at more than [mapTileFreshFor] ago would go blank.
class OfflineTileClient extends BaseClient {
  OfflineTileClient(this._cache, [Client? inner])
    : _inner = CheckedTileClient(inner ?? RetryClient(Client()));

  final MapCachingProvider _cache;
  final Client _inner;

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    try {
      return await _inner.send(request);
    } on RequestAbortedException {
      rethrow; // The tile went off screen: nothing to show.
    } on Object catch (e) {
      if (e is! ClientException && e is! SocketException) rethrow;
      if (!await _isSaved(request.url.toString())) rethrow;
      return StreamedResponse(
        const Stream.empty(),
        HttpStatus.notModified,
        request: request,
        headers: {HttpHeaders.etagHeader: offlineTileEtag},
      );
    }
  }

  Future<bool> _isSaved(String url) async {
    try {
      return await _cache.getTile(url) != null;
    } on Object {
      return false;
    }
  }

  @override
  void close() => _inner.close();
}

/// Saved map tiles, except that a stand-in reply from [OfflineTileClient]
/// doesn't count as the server confirming a tile. The tile stays stale, so
/// it is checked again once there is signal.
class KeepStaleTiles implements MapCachingProvider {
  const KeepStaleTiles(this._saved);

  final MapCachingProvider _saved;

  @override
  bool get isSupported => _saved.isSupported;

  @override
  Future<CachedMapTile?> getTile(String url) async {
    final tile = await _saved.getTile(url);
    // One from before tiles were checked, or that was changed since.
    return tile == null || checkedTile(tile.bytes) == null ? null : tile;
  }

  @override
  Future<void> putTile({
    required String url,
    required CachedMapTileMetadata metadata,
    Uint8List? bytes,
  }) async {
    if (bytes == null && metadata.etag == offlineTileEtag) return;
    await _saved.putTile(url: url, metadata: metadata, bytes: bytes);
  }
}
