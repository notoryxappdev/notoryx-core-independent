/// Downloading a part of the map to use with no signal.
///
/// The public OpenStreetMap tile servers don't allow this, so the app never
/// does it with them. It uses Stadia Maps, with the person's own key from
/// their own account there. Each area is kept as an MBTiles file, read the
/// same way as a map pack the person brings.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'capped_fetch.dart';
import 'cover_mode.dart';
import 'map_packs.dart';
import 'trail_data.dart' show TrailBox;
import 'demo_mode.dart';

/// The furthest out and closest in that can be downloaded.
const minMapZoom = 3, maxMapZoom = 18;

/// The zooms offered to start with: from a whole valley to single paths.
const usualMapZooms = (min: 10, max: 15);

/// The most tiles one area can have.
const maxMapTiles = 40000;

/// The room all downloaded areas may take together.
const maxMapStorage = 2 * 1000 * 1000 * 1000;

/// A tile is about this big, for the estimate.
const usualTileBytes = 25 * 1000;

/// The largest tile that's read.
const maxTileBytes = 1000 * 1000;

/// The longest name an area can have.
const maxMapAreaName = 60;

/// How many tiles are fetched at the same time.
const _together = 4;

/// After this many tiles in a row fail, there is no point going on.
const _hopeless = 20;

/// What the app calls itself to the map service. It says nothing about the
/// person.
const mapDownloadUserAgent = 'NOTORYX-Independent map download';

/// Who made the downloaded maps, shown on every map that uses them.
const downloadedMapCredit = '© Stadia Maps © OpenMapTiles © OpenStreetMap';

/// The looks a downloaded map can have.
enum MapStyle {
  outdoors('outdoors'),
  streets('osm_bright'),
  plain('alidade_smooth');

  const MapStyle(this.path);

  /// Its name in the service's addresses.
  final String path;
}

/// One tile's place in the grid.
typedef TileSpot = ({int z, int x, int y});

/// A block of tiles at one zoom.
typedef TileBlock = ({int z, int left, int right, int top, int bottom});

/// The tiles covering [box] at zoom [z].
TileBlock tileBlock(TrailBox box, int z) {
  final side = 1 << z;
  int column(double lon) =>
      ((lon + 180) / 360 * side).floor().clamp(0, side - 1);
  int row(double lat) {
    final phi = lat.clamp(-85.0511, 85.0511) * math.pi / 180;
    final y = (1 - math.log(math.tan(phi) + 1 / math.cos(phi)) / math.pi) / 2;
    return (y * side).floor().clamp(0, side - 1);
  }

  return (
    z: z,
    left: column(box.west),
    right: column(box.east),
    top: row(box.north),
    bottom: row(box.south),
  );
}

/// What to download.
typedef MapAreaPlan = ({
  String name,
  TrailBox box,
  int minZoom,
  int maxZoom,
  MapStyle style,
});

/// How many tiles [plan] needs.
int countTiles(MapAreaPlan plan) {
  var count = 0;
  for (var z = plan.minZoom; z <= plan.maxZoom; z++) {
    final b = tileBlock(plan.box, z);
    count += (b.right - b.left + 1) * (b.bottom - b.top + 1);
  }
  return count;
}

/// Every tile of [plan], furthest out first.
Iterable<TileSpot> tilesOf(MapAreaPlan plan) sync* {
  for (var z = plan.minZoom; z <= plan.maxZoom; z++) {
    final b = tileBlock(plan.box, z);
    for (var x = b.left; x <= b.right; x++) {
      for (var y = b.top; y <= b.bottom; y++) {
        yield (z: z, x: x, y: y);
      }
    }
  }
}

// The person's key

/// Keeps the person's map key. Tests replace this.
abstract interface class MapKeyStore {
  Future<String?> read();

  /// Saves [key], or forgets it when null. False when the phone can't keep
  /// it safely.
  Future<bool> write(String? key);
}

class _SecureMapKey implements MapKeyStore {
  const _SecureMapKey();

  static const _storage = FlutterSecureStorage();
  static const _name = 'map_download_key';

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _name);
    } on Object {
      return null;
    }
  }

  @override
  Future<bool> write(String? key) async {
    try {
      await (key == null
          ? _storage.delete(key: _name)
          : _storage.write(key: _name, value: key));
      return true;
    } on Object {
      return false;
    }
  }
}

final mapKeyStoreProvider = Provider<MapKeyStore>(
  (ref) => const _SecureMapKey(),
);

/// Whether a key is saved. The key itself is never shown again.
final hasMapKeyProvider = FutureProvider<bool>(
  (ref) async => await ref.watch(mapKeyStoreProvider).read() != null,
);

/// Whether [text] could be a key: letters, digits and dashes.
bool looksLikeMapKey(String text) =>
    RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(text);

// The areas on the phone

/// A downloaded area.
typedef MapArea = ({
  MapPackInfo pack,
  MapAreaPlan plan,

  /// How many tiles it should have. Fewer in [pack] means some are missing.
  int wanted,
});

/// Folder the areas are in. Tests replace this.
final mapAreaDirProvider = FutureProvider<Directory>((ref) async {
  final support = await getApplicationSupportDirectory();
  return Directory(p.join(support.path, 'map_areas')).create(recursive: true);
});

/// Makes the connection a download uses. Tests replace this.
final mapAreaClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// Waits. Tests replace this so they don't.
final mapAreaPauseProvider = Provider<Future<void> Function(Duration)>(
  (ref) => Future<void>.delayed,
);

/// The area in the file at [path], or null when it isn't one.
MapArea? readMapArea(String path) {
  Database? db;
  try {
    final pack = readMapPack(path);
    db = sqlite3.open(path, mode: OpenMode.readOnly);
    final meta = {
      for (final row in db.select('SELECT name, value FROM metadata'))
        '${row['name']}': '${row['value']}',
    };
    final bounds = pack.bounds;
    final min = int.tryParse(meta['minzoom'] ?? '');
    final max = int.tryParse(meta['maxzoom'] ?? '');
    final style = MapStyle.values.asNameMap()[meta['style']];
    if (bounds == null || min == null || max == null || style == null) {
      return null;
    }
    if (min < minMapZoom || max > maxMapZoom || min > max) return null;
    final MapAreaPlan plan = (
      name: pack.name,
      box: (
        west: bounds[0],
        south: bounds[1],
        east: bounds[2],
        north: bounds[3],
      ),
      minZoom: min,
      maxZoom: max,
      style: style,
    );
    return (pack: pack, plan: plan, wanted: countTiles(plan));
  } on Object {
    return null; // Damaged, or being written right now.
  } finally {
    db?.close();
  }
}

/// Opens the file at [path] for writing once. When the app was closed in the
/// middle of saving, that undoes the unfinished part, which a file opened
/// only for reading can't.
void _recover(String path) {
  Database? db;
  try {
    db = sqlite3.open(path, mode: OpenMode.readWrite)
      ..select('SELECT COUNT(*) FROM sqlite_master');
  } on SqliteException {
    // Beyond repair.
  } finally {
    db?.close();
  }
}

/// A file in the areas' folder that can't be used, even after trying to
/// repair it.
typedef DamagedMapArea = ({String fileName, int bytes});

final _mapAreaFilesProvider =
    FutureProvider<({List<MapArea> areas, List<DamagedMapArea> damaged})>((
      ref,
    ) async {
      final dir = await ref.watch(mapAreaDirProvider.future);
      final areas = <MapArea>[];
      final damaged = <DamagedMapArea>[];
      for (final file in dir.listSync().whereType<File>()) {
        final path = file.path;
        if (!path.endsWith('.mbtiles')) continue;
        var area = readMapArea(path);
        if (area == null) {
          _recover(path);
          area = readMapArea(path);
        }
        if (area != null) {
          areas.add(area);
        } else {
          damaged.add((fileName: p.basename(path), bytes: file.lengthSync()));
        }
      }
      return (
        areas: areas..sort((a, b) => a.pack.name.compareTo(b.pack.name)),
        damaged: damaged,
      );
    });

/// The downloaded areas, by name.
final mapAreasProvider = FutureProvider<List<MapArea>>(
  (ref) async => (await ref.watch(_mapAreaFilesProvider.future)).areas,
);

/// The files that can only be deleted: none while the cover is up, or while
/// a download is filling one of them.
final damagedMapAreasProvider = FutureProvider<List<DamagedMapArea>>(
  (ref) async =>
      ref.watch(coverModeProvider) ||
          ref.watch(mapDownloadProvider.select((d) => d != null))
      ? const []
      : (await ref.watch(_mapAreaFilesProvider.future)).damaged,
);

/// The files of the downloaded areas, for the map to draw from.
final mapAreaPathsProvider = FutureProvider<List<String>>((ref) async {
  final areas = await ref.watch(mapAreasProvider.future);
  if (areas.isEmpty) return const [];
  final dir = await ref.watch(mapAreaDirProvider.future);
  return [for (final a in areas) p.join(dir.path, a.pack.fileName)];
});

/// The areas for the list of them: none while the cover is up.
final listedMapAreasProvider = FutureProvider<List<MapArea>>(
  (ref) async => ref.watch(coverModeProvider)
      ? const []
      : await ref.watch(mapAreasProvider.future),
);

/// Deletes the area in [fileName].
Future<void> deleteMapArea(WidgetRef ref, String fileName) async {
  refuseInDemo(ref.read(demoModeProvider));
  final dir = await ref.read(mapAreaDirProvider.future);
  final path = p.join(dir.path, p.basename(fileName));
  for (final file in [File(path), File('$path-journal')]) {
    if (file.existsSync()) await file.delete();
  }
  ref.invalidate(_mapAreaFilesProvider);
}

// Downloading

/// How a download ended.
enum MapDownloadEnd {
  /// Every tile is there.
  finished,

  /// It got to the end, but some tiles wouldn't come.
  someMissing,

  /// The person stopped it. What came so far is kept.
  cancelled,

  /// The service doesn't accept the key.
  badKey,

  /// The service says it was asked too often, or the plan is used up.
  limit,

  noConnection,

  /// Over [maxMapStorage].
  full,

  /// The phone wouldn't save it.
  notSaved,
}

/// How far a download is.
typedef MapDownload = ({String name, int done, int failed, int total});

/// The download going on now, or null. It goes on when its screen is left.
final mapDownloadProvider = NotifierProvider<MapDownloader, MapDownload?>(
  MapDownloader.new,
);

/// Downloads areas, one at a time.
class MapDownloader extends Notifier<MapDownload?> {
  CancelSwitch? _cancel;

  @override
  MapDownload? build() {
    ref.onDispose(() => _cancel?.cancel());
    return null;
  }

  /// Stops the download and keeps the tiles that came.
  void cancel() => _cancel?.cancel();

  /// Downloads [plan] with the saved key. [into] is the file of an area to
  /// finish: tiles it has aren't fetched again. Null when another download
  /// is going on.
  Future<MapDownloadEnd?> download(MapAreaPlan plan, {String? into}) async {
    if (state != null) return null;
    refuseInDemo(ref.read(demoModeProvider));
    final cancel = _cancel = CancelSwitch();
    final total = countTiles(plan);
    state = (name: plan.name, done: 0, failed: 0, total: total);
    final client = ref.read(mapAreaClientProvider)();
    _AreaFile? file;
    try {
      final key = await ref.read(mapKeyStoreProvider).read();
      if (key == null) return MapDownloadEnd.badKey;
      final dir = await ref.read(mapAreaDirProvider.future);
      final used = _folderBytes(dir);
      if (total > maxMapTiles || used >= maxMapStorage) {
        return MapDownloadEnd.full;
      }
      final name = into ?? '${DateTime.now().microsecondsSinceEpoch}.mbtiles';
      file = _AreaFile(p.join(dir.path, name), plan);
      return await _fetchAll(
        client,
        key,
        plan,
        file,
        cancel,
        room: maxMapStorage - used,
      );
    } on Object {
      return MapDownloadEnd.notSaved;
    } finally {
      client.close();
      file?.finish();
      _cancel = null;
      if (ref.mounted) {
        state = null;
        ref.invalidate(_mapAreaFilesProvider);
      }
    }
  }

  Future<MapDownloadEnd> _fetchAll(
    http.Client client,
    String key,
    MapAreaPlan plan,
    _AreaFile file,
    CancelSwitch cancel, {
    required int room,
  }) async {
    final pause = ref.read(mapAreaPauseProvider);
    final spots = tilesOf(plan).iterator;
    var done = 0, failed = 0, failedInARow = 0, bytes = 0, waits = 0;
    MapDownloadEnd? stop;
    // The rest that every worker takes when the service asks for one, and
    // how many there have been.
    Future<void>? resting;
    var rests = 0;
    void show() {
      if (!ref.mounted) return;
      state = (
        name: plan.name,
        done: done,
        failed: failed,
        total: countTiles(plan),
      );
    }

    void missed() {
      failed++;
      if (++failedInARow >= _hopeless) stop ??= MapDownloadEnd.noConnection;
    }

    Future<void> one(TileSpot spot) async {
      while (true) {
        while (resting != null) {
          await resting;
        }
        if (stop != null || cancel.isCancelled) return;
        final before = rests;
        final Fetched reply;
        try {
          reply = await fetchCapped(
            client,
            http.Request(
              'GET',
              Uri.https(
                'tiles.stadiamaps.com',
                '/tiles/${plan.style.path}/${spot.z}/${spot.x}/${spot.y}.png',
                {'api_key': key},
              ),
            )..headers['User-Agent'] = mapDownloadUserAgent,
            maxBytes: maxTileBytes,
            timeout: const Duration(seconds: 20),
            cancel: cancel,
          );
        } on FetchException catch (e) {
          if (e.problem != FetchProblem.cancelled) missed();
          return;
        }
        switch (reply.status) {
          case 200 when _isPicture(reply.bytes):
            file.add(spot, reply.bytes);
            failedInARow = 0;
            waits = 0;
            done++;
            bytes += reply.bytes.length;
            if (bytes > room) stop ??= MapDownloadEnd.full;
            return;
          case 401 || 403:
            stop ??= MapDownloadEnd.badKey;
            return;
          case 429:
            // Another worker's answer already started the rest that this
            // one asks for.
            if (before != rests) continue;
            // Asked too fast. Everyone waits as long as it says, a few times
            // at most without a single tile in between.
            if (++waits > 5) {
              stop ??= MapDownloadEnd.limit;
              return;
            }
            rests++;
            final seconds = int.tryParse(reply.headers['retry-after'] ?? '');
            resting = cancel
                .cutShort(pause(Duration(seconds: (seconds ?? 5).clamp(1, 60))))
                .whenComplete(() => resting = null);
          default:
            missed();
            return;
        }
      }
    }

    Future<void> worker() async {
      while (stop == null && !cancel.isCancelled && spots.moveNext()) {
        final spot = spots.current;
        if (file.has(spot)) {
          done++;
          // Lets the screen breathe while going through saved tiles.
          if (done % 500 == 0) await Future<void>.delayed(Duration.zero);
        } else {
          await one(spot);
        }
        show();
      }
    }

    await Future.wait([for (var i = 0; i < _together; i++) worker()]);
    if (stop case final why?) return why;
    if (cancel.isCancelled) return MapDownloadEnd.cancelled;
    return failed == 0 ? MapDownloadEnd.finished : MapDownloadEnd.someMissing;
  }
}

int _folderBytes(Directory dir) => dir.listSync().whereType<File>().fold(
  0,
  (sum, file) => sum + file.lengthSync(),
);

/// Whether [bytes] start like a PNG, JPEG or WebP picture. An error page
/// sent as if all was well is not a tile.
bool _isPicture(Uint8List bytes) {
  bool starts(List<int> start, [int at = 0]) {
    if (bytes.length < at + start.length) return false;
    for (var i = 0; i < start.length; i++) {
      if (bytes[at + i] != start[i]) return false;
    }
    return true;
  }

  return starts(const [0x89, 0x50, 0x4E, 0x47]) ||
      starts(const [0xFF, 0xD8, 0xFF]) ||
      (starts(const [0x52, 0x49, 0x46, 0x46]) &&
          starts(const [0x57, 0x45, 0x42, 0x50], 8));
}

/// The MBTiles file being filled.
class _AreaFile {
  _AreaFile(this._path, MapAreaPlan plan) : _db = sqlite3.open(_path) {
    try {
      _describe(plan);
    } on Object {
      _db.close(); // which undoes what wasn't finished
      rethrow;
    }
  }

  /// Writes what the file holds, all of it or nothing: a file that lost its
  /// description can't be read any more.
  void _describe(MapAreaPlan plan) {
    _db
      ..execute('BEGIN')
      ..execute('CREATE TABLE IF NOT EXISTS metadata (name TEXT, value TEXT)')
      ..execute(
        'CREATE TABLE IF NOT EXISTS tiles (zoom_level INTEGER, '
        'tile_column INTEGER, tile_row INTEGER, tile_data BLOB, '
        'PRIMARY KEY (zoom_level, tile_column, tile_row))',
      )
      ..execute('DELETE FROM metadata');
    final box = plan.box;
    final meta = {
      'name': String.fromCharCodes(plan.name.trim().runes.take(maxMapAreaName)),
      'format': 'png',
      'type': 'baselayer',
      'version': '1',
      'minzoom': '${plan.minZoom}',
      'maxzoom': '${plan.maxZoom}',
      'bounds': '${box.west},${box.south},${box.east},${box.north}',
      'attribution': downloadedMapCredit,
      'style': plan.style.name,
    };
    for (final MapEntry(:key, :value) in meta.entries) {
      _db.execute('INSERT INTO metadata VALUES (?, ?)', [key, value]);
    }
    _db.execute('COMMIT');
  }

  final String _path;
  final Database _db;
  int _open = 0;

  static int _row(TileSpot s) => (1 << s.z) - 1 - s.y;

  bool has(TileSpot s) => _db.select(
    'SELECT 1 FROM tiles '
    'WHERE zoom_level = ? AND tile_column = ? AND tile_row = ?',
    [s.z, s.x, _row(s)],
  ).isNotEmpty;

  /// Adds a tile. They're saved to disk fifty at a time.
  void add(TileSpot s, Uint8List bytes) {
    if (_open == 0) _db.execute('BEGIN');
    _db.execute('INSERT OR REPLACE INTO tiles VALUES (?, ?, ?, ?)', [
      s.z,
      s.x,
      _row(s),
      bytes,
    ]);
    if (++_open == 50) _commit();
  }

  void _commit() {
    if (_open > 0) _db.execute('COMMIT');
    _open = 0;
  }

  /// Saves what's left and closes the file; deletes it when it's empty.
  void finish() {
    var empty = false;
    try {
      _commit();
      empty = _db.select('SELECT 1 FROM tiles LIMIT 1').isEmpty;
    } on SqliteException {
      // Out of room: what was saved before stays.
    } finally {
      _db.close();
    }
    if (!empty) return;
    try {
      File(_path).deleteSync();
    } on FileSystemException {
      // An empty file isn't listed.
    }
  }
}
