/// What a wardrive keeps besides its pings and their answers.
///
/// Pings answered in both directions live in the database's own wardrive
/// tables, where the coverage pages read them too. Everything those tables
/// have no room for is kept as JSON in the settings table, in small pieces
/// that are only ever added to: what was heard in passing, channel posts,
/// places where a ping was held back, noise readings, and how good each
/// position was. Each point is saved as it's made, so a drive survives the
/// app being closed in the middle of it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart' show NodeType;
import 'connection.dart';
import 'cover_mode.dart';

/// How many drives are kept.
const maxDrives = 20;

/// How many pings, passive points and skipped marks one drive holds.
const maxDrivePings = 2000;
const maxDrivePassive = 3000;
const maxDriveSkipped = 2000;

/// How many noise readings one drive holds.
const maxDriveNoise = 2000;

/// Entries in one saved piece. Adding a point rewrites only the last piece.
const _pieceSize = 40;

/// How a point came about.
enum WardriveKind {
  /// Every repeater in range was asked to answer.
  discovery,

  /// A round trip to one chosen repeater.
  trace,

  /// A post in a channel, and which repeaters passed it on.
  channel,

  /// A repeater heard in passing, with nothing sent.
  passive,

  /// A place where a timed ping was held back.
  skipped;

  /// Whether something was sent.
  bool get sent => this != passive && this != skipped;

  static WardriveKind? byName(Object? name) =>
      values.where((k) => k.name == name).firstOrNull;
}

/// One repeater at one point.
@immutable
final class WardriveReply {
  const WardriveReply({
    required this.repeater,
    this.there,
    this.here,
    this.rssi,
  });

  /// The repeater's key in lower case hex, or as much of its start as is
  /// known.
  final String repeater;

  /// How well it heard this radio, in dB, when it said so.
  final double? there;

  /// How well this radio heard it, in dB.
  final double? here;

  /// Its signal here in dBm, when known.
  final int? rssi;

  /// The weaker direction, since a link is only as good as its worse side.
  /// With one direction known, that one.
  double? get weaker => switch ((there, here)) {
    (final a?, final b?) => math.min(a, b),
    (final a, final b) => a ?? b,
  };

  bool get bothWays => there != null && here != null;
}

/// Whether two repeater ids can be the same repeater: one is the start of
/// the other.
bool sameRepeater(String a, String b) => a.startsWith(b) || b.startsWith(a);

/// One point of a drive.
@immutable
final class WardriveRecord {
  const WardriveRecord({
    required this.kind,
    required this.at,
    required this.latitude,
    required this.longitude,
    this.accuracy,
    this.noise,
    this.fromRadio = false,
    this.replies = const [],
  });

  final WardriveKind kind;

  /// Unix milliseconds.
  final int at;
  final double latitude;
  final double longitude;

  /// How exact the position is, in metres, when known.
  final double? accuracy;

  /// The background noise then, in dBm, when known.
  final int? noise;

  /// Whether the position is the radio's own and not the phone's.
  final bool fromRadio;
  final List<WardriveReply> replies;

  LatLng get place => LatLng(latitude, longitude);

  Map<String, Object?> _encode() => {
    't': kind.name,
    'at': at,
    'lat': latitude,
    'lon': longitude,
    ..._extra,
    if (replies.isNotEmpty)
      'r': [
        for (final r in replies) [r.repeater, r.there, r.here, r.rssi],
      ],
  };

  Map<String, Object?> get _extra => {
    'a': ?accuracy,
    'n': ?noise,
    if (fromRadio) 'radio': 1,
  };

  static WardriveRecord? _decode(Map<String, Object?> j) {
    final kind = WardriveKind.byName(j['t']);
    final (at, lat, lon) = (j['at'], j['lat'], j['lon']);
    if (kind == null || at is! int || lat is! num || lon is! num) return null;
    return WardriveRecord(
      kind: kind,
      at: at,
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
      accuracy: (j['a'] as num?)?.toDouble(),
      noise: (j['n'] as num?)?.toInt(),
      fromRadio: j['radio'] == 1,
      replies: [
        if (j['r'] case final List<Object?> list)
          for (final r in list)
            if (r case [
              final String repeater,
              final num? there,
              final num? here,
              final num? rssi,
            ])
              WardriveReply(
                repeater: repeater,
                there: there?.toDouble(),
                here: here?.toDouble(),
                rssi: rssi?.toInt(),
              ),
      ],
    );
  }
}

/// The background noise at one moment.
typedef NoiseReading = ({int at, int dbm});

/// What is known about a drive as a whole.
@immutable
final class WardriveMeta {
  const WardriveMeta({
    required this.id,
    this.cutShort = false,
    this.imported = false,
  });

  /// Names the drive in exported files, so one read twice is recognised.
  final String id;

  /// Whether the app closed before the drive was stopped.
  final bool cutShort;

  /// Whether it was read from a file.
  final bool imported;

  String encode() =>
      jsonEncode({'id': id, if (cutShort) 'cut': 1, if (imported) 'file': 1});

  static WardriveMeta? decode(String? raw) {
    if (raw == null) return null;
    try {
      if (jsonDecode(raw)
          case {'id': final String id} && final Map<Object?, Object?> j) {
        return WardriveMeta(
          id: id,
          cutShort: j['cut'] == 1,
          imported: j['file'] == 1,
        );
      }
    } on FormatException {
      // Written by something else.
    }
    return null;
  }
}

/// A new name for a drive in files.
String newDriveId([math.Random? random]) {
  final rng = random ?? math.Random.secure();
  return [
    for (var i = 0; i < 8; i++)
      rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

String _logPrefix(int drive) => 'wardrive.log:$drive:';
String wardriveMetaSetting(int drive) => 'wardrive.meta:$drive';

/// Everything recorded on one drive, oldest first.
@immutable
final class DriveData {
  const DriveData({
    required this.id,
    required this.name,
    required this.startedAt,
    this.endedAt,
    this.meta,
    this.records = const [],
    this.noise = const [],
  });

  /// Its row in the database.
  final int id;
  final String name;

  /// Unix milliseconds.
  final int startedAt;
  final int? endedAt;
  final WardriveMeta? meta;
  final List<WardriveRecord> records;
  final List<NoiseReading> noise;
}

/// Adds to the log of one drive. Entries are written in the order they come.
class WardriveLogWriter {
  WardriveLogWriter(this._store, this.drive);

  final MeshStore _store;
  final int drive;
  final _entries = <Map<String, Object?>>[];
  int _piece = 0;
  Future<void> _work = Future.value();

  Future<void> addRecord(WardriveRecord r) => _add([r._encode()]);

  Future<void> addNoise(NoiseReading n) => _add([
    {'t': 'noise', 'at': n.at, 'dbm': n.dbm},
  ]);

  /// What the ping tables have no room for, about ping row [ping].
  Future<void> addPingExtra(int ping, WardriveRecord r) => _add([
    {'t': 'ping', 'id': ping, 'k': r.kind.name, ...r._extra},
  ]);

  Future<void> _addAll(List<Map<String, Object?>> entries) async {
    for (var i = 0; i < entries.length; i += _pieceSize) {
      await _add(entries.sublist(i, math.min(i + _pieceSize, entries.length)));
    }
  }

  Future<void> _add(List<Map<String, Object?>> entries) {
    if (_entries.isNotEmpty && _entries.length + entries.length > _pieceSize) {
      _piece++;
      _entries.clear();
    }
    _entries.addAll(entries);
    final key = '${_logPrefix(drive)}${_piece.toString().padLeft(5, '0')}';
    final value = jsonEncode(_entries);
    // One write that fails mustn't stop the ones after it.
    final write = _work.then((_) => _store.saveSetting(key, value));
    _work = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }
}

/// Saves a ping that every reply measured both ways for goes in the ping
/// tables; the rest goes in the log.
Future<void> saveWardriveRecord(
  MeshDatabase db,
  WardriveLogWriter log,
  WardriveRecord r,
) async {
  final inTables =
      (r.kind == WardriveKind.discovery || r.kind == WardriveKind.trace) &&
      r.replies.every((reply) => reply.bothWays);
  if (!inTables) return log.addRecord(r);
  final ping = await db.transaction(() => _insertPing(db, log.drive, r));
  await log.addPingExtra(ping, r);
}

Future<int> _insertPing(MeshDatabase db, int drive, WardriveRecord r) async {
  final ping = await db
      .into(db.wardrivePings)
      .insert(
        WardrivePingsCompanion.insert(
          drive: drive,
          at: r.at,
          latitude: r.latitude,
          longitude: r.longitude,
        ),
      );
  for (final h in r.replies) {
    await db
        .into(db.wardriveHits)
        .insert(
          WardriveHitsCompanion.insert(
            ping: ping,
            repeaterKey: h.repeater,
            heardUs: h.there!,
            weHeard: h.here!,
            // The table wants a number. No real signal is 0 dBm, so that
            // stands for not known.
            rssi: h.rssi ?? 0,
          ),
        );
  }
  return ping;
}

/// Saves a whole drive read from a file.
Future<int> saveImportedDrive(
  MeshDatabase db, {
  required String name,
  required String fileId,
  required int startedAt,
  required int endedAt,
  required List<WardriveRecord> records,
  required List<NoiseReading> noise,
}) => db.transaction(() async {
  final store = MeshStore(db);
  final drive = await db
      .into(db.wardrives)
      .insert(
        WardrivesCompanion.insert(
          name: name,
          startedAt: startedAt,
          endedAt: Value(endedAt),
        ),
      );
  await store.saveSetting(
    wardriveMetaSetting(drive),
    WardriveMeta(id: fileId, imported: true).encode(),
  );
  final log = WardriveLogWriter(store, drive);
  final entries = <Map<String, Object?>>[];
  for (final r in records) {
    final inTables =
        (r.kind == WardriveKind.discovery || r.kind == WardriveKind.trace) &&
        r.replies.every((reply) => reply.bothWays);
    if (inTables) {
      final ping = await _insertPing(db, drive, r);
      entries.add({'t': 'ping', 'id': ping, 'k': r.kind.name, ...r._extra});
    } else {
      entries.add(r._encode());
    }
  }
  for (final n in noise) {
    entries.add({'t': 'noise', 'at': n.at, 'dbm': n.dbm});
  }
  await log._addAll(entries);
  return drive;
});

/// Reads one drive, or all of them, the newest first.
Future<List<DriveData>> loadDrives(MeshDatabase db, {int? only}) async {
  final store = MeshStore(db);
  final drives =
      await (db.select(db.wardrives)
            ..where(
              (d) => only == null ? const Constant(true) : d.id.equals(only),
            )
            ..orderBy([(d) => OrderingTerm.desc(d.id)]))
          .get();
  final out = <DriveData>[];
  for (final d in drives) {
    final pings = await (db.select(
      db.wardrivePings,
    )..where((p) => p.drive.equals(d.id))).get();
    final hits = await (db.select(db.wardriveHits).join([
      innerJoin(
        db.wardrivePings,
        db.wardrivePings.id.equalsExp(db.wardriveHits.ping),
        useColumns: false,
      ),
    ])..where(db.wardrivePings.drive.equals(d.id))).get();
    final replies = <int, List<WardriveReply>>{};
    for (final row in hits) {
      final h = row.readTable(db.wardriveHits);
      (replies[h.ping] ??= []).add(
        WardriveReply(
          repeater: h.repeaterKey.toLowerCase(),
          there: h.heardUs,
          here: h.weHeard,
          rssi: h.rssi == 0 ? null : h.rssi,
        ),
      );
    }
    final pieces = await store.watchSettingsWithPrefix(_logPrefix(d.id)).first;
    final records = <WardriveRecord>[];
    final noise = <NoiseReading>[];
    final extras = <int, Map<String, Object?>>{};
    for (final key in pieces.keys.toList()..sort()) {
      final Object? list;
      try {
        list = jsonDecode(pieces[key]!);
      } on FormatException {
        continue; // one damaged piece doesn't lose the rest
      }
      if (list is! List) continue;
      for (final e in list) {
        if (e is! Map<String, Object?>) continue;
        switch (e) {
          case {'t': 'noise', 'at': final int at, 'dbm': final int dbm}:
            noise.add((at: at, dbm: dbm));
          case {'t': 'ping', 'id': final int id}:
            extras[id] = e;
          default:
            if (WardriveRecord._decode(e) case final r?) records.add(r);
        }
      }
    }
    for (final p in pings) {
      final extra = extras[p.id];
      records.add(
        WardriveRecord(
          kind: WardriveKind.byName(extra?['k']) ?? WardriveKind.discovery,
          at: p.at,
          latitude: p.latitude,
          longitude: p.longitude,
          accuracy: (extra?['a'] as num?)?.toDouble(),
          noise: (extra?['n'] as num?)?.toInt(),
          fromRadio: extra?['radio'] == 1,
          replies: replies[p.id] ?? const [],
        ),
      );
    }
    records.sort((a, b) => a.at.compareTo(b.at));
    noise.sort((a, b) => a.at.compareTo(b.at));
    out.add(
      DriveData(
        id: d.id,
        name: d.name,
        startedAt: d.startedAt,
        endedAt: d.endedAt,
        meta: WardriveMeta.decode(
          await store.setting(wardriveMetaSetting(d.id)),
        ),
        records: records,
        noise: noise,
      ),
    );
  }
  return out;
}

/// The drive's name in files, given to it now if it has none yet.
Future<String> driveFileId(MeshStore store, int drive) async {
  late String id;
  await store.changeSetting(wardriveMetaSetting(drive), (raw) {
    final meta = WardriveMeta.decode(raw) ?? WardriveMeta(id: newDriveId());
    id = meta.id;
    return meta.encode();
  });
  return id;
}

/// Ends the drives the app closed in the middle of, at their last point.
/// [except] is the one being recorded now. Says how many there were.
Future<int> endCutShortDrives(MeshDatabase db, {int? except}) async {
  final store = MeshStore(db);
  final open = await (db.select(
    db.wardrives,
  )..where((d) => d.endedAt.isNull())).get();
  var ended = 0;
  for (final d in open) {
    if (d.id == except) continue;
    final data = (await loadDrives(db, only: d.id)).firstOrNull;
    if (data == null) continue;
    final last = [
      d.startedAt,
      ?data.records.lastOrNull?.at,
      ?data.noise.lastOrNull?.at,
    ].reduce(math.max);
    await (db.update(db.wardrives)..where((w) => w.id.equals(d.id))).write(
      WardrivesCompanion(endedAt: Value(last)),
    );
    await store.saveSetting(
      wardriveMetaSetting(d.id),
      WardriveMeta(id: data.meta?.id ?? newDriveId(), cutShort: true).encode(),
    );
    ended++;
  }
  return ended;
}

/// Deletes drive [id] and everything recorded on it.
Future<void> deleteWardrive(
  MeshDatabase db,
  int id,
) => db.transaction(() async {
  final pings = await (db.select(
    db.wardrivePings,
  )..where((p) => p.drive.equals(id))).get();
  for (final p in pings) {
    await (db.delete(db.wardriveHits)..where((h) => h.ping.equals(p.id))).go();
  }
  await (db.delete(db.wardrivePings)..where((p) => p.drive.equals(id))).go();
  final prefix = _logPrefix(id);
  await (db.delete(
    db.settings,
  )..where((s) => s.key.substr(1, prefix.length).equals(prefix))).go();
  await MeshStore(db).removeSetting(wardriveMetaSetting(id));
  await (db.delete(db.wardrives)..where((d) => d.id.equals(id))).go();
});

/// Drive [int], or every drive for null, kept up to date while it grows.
final driveDataProvider = StreamProvider.autoDispose
    .family<List<DriveData>, int?>(
      (ref, only) => uncovered(ref, const [], () {
        final db = ref.watch(databaseProvider);
        return _driveChanges(db, only);
      }),
    );

Stream<List<DriveData>> _driveChanges(MeshDatabase db, int? only) {
  final prefix = only == null ? 'wardrive.log:' : _logPrefix(only);
  late final StreamController<List<DriveData>> out;
  final subs = <StreamSubscription<Object?>>[];
  var loading = false;
  var again = false;
  Future<void> load() async {
    if (loading) {
      again = true;
      return;
    }
    loading = true;
    try {
      do {
        again = false;
        final data = await loadDrives(db, only: only);
        if (!out.isClosed && out.hasListener) out.add(data);
      } while (again && out.hasListener);
    } on Object catch (e, s) {
      if (!out.isClosed) out.addError(e, s);
    } finally {
      loading = false;
    }
  }

  // Other settings change often; only this log's pieces matter.
  Map<String, String>? before;
  out = StreamController<List<DriveData>>(
    onListen: () {
      subs
        ..add(db.select(db.wardrives).watch().listen((_) => load()))
        ..add(
          MeshStore(db).watchSettingsWithPrefix(prefix).listen((now) {
            if (mapEquals(before, now)) return;
            before = now;
            unawaited(load());
          }),
        );
    },
    onCancel: () async {
      for (final s in subs) {
        await s.cancel();
      }
    },
  );
  return out.stream;
}

// ---------------------------------------------------------------------------
// Squares on the map.

const _metresPerDegLat = 110540.0;
const _metresPerDegLon = 111320.0;

/// A square of [size] metres on a grid over the whole world, so the same
/// place is in the same square on every drive.
typedef MapSquare = ({int size, int row, int col});

double _colWidth(int row, int size) {
  final middle = (row + 0.5) * size / _metresPerDegLat;
  final scale = math.cos(middle.clamp(-89.0, 89.0) * math.pi / 180);
  return size / (_metresPerDegLon * scale);
}

/// The square of [size] metres holding [p].
MapSquare squareOf(LatLng p, int size) {
  final row = (p.latitude * _metresPerDegLat / size).floor();
  return (
    size: size,
    row: row,
    col: (p.longitude / _colWidth(row, size)).floor(),
  );
}

/// The corners of [s], in order around it.
List<LatLng> squareCorners(MapSquare s) {
  double lat(int row) => (row * s.size / _metresPerDegLat).clamp(-90.0, 90.0);
  final width = _colWidth(s.row, s.size);
  double lon(int col) => (col * width).clamp(-180.0, 180.0);
  return [
    LatLng(lat(s.row), lon(s.col)),
    LatLng(lat(s.row), lon(s.col + 1)),
    LatLng(lat(s.row + 1), lon(s.col + 1)),
    LatLng(lat(s.row + 1), lon(s.col)),
  ];
}

/// What was found in a square, the best thing first.
enum SquareResult {
  /// A repeater answered and was heard.
  bothWays,

  /// A repeater passed on a post, so it hears this radio there.
  repeaterOnly,

  /// A repeater was heard, but nothing of ours got through.
  passive,

  /// Something was sent and nobody answered.
  noAnswer,

  /// Pings were held back there.
  skipped,
}

/// Everything recorded in one square.
@immutable
final class SquareSummary {
  const SquareSummary({
    required this.square,
    required this.result,
    required this.answered,
    required this.unanswered,
    required this.passive,
    required this.skipped,
    required this.lastAt,
    required this.repeaters,
  });

  final MapSquare square;
  final SquareResult result;

  /// Pings with and without an answer, points heard in passing, and pings
  /// held back.
  final int answered;
  final int unanswered;
  final int passive;
  final int skipped;

  /// The newest of them, Unix milliseconds.
  final int lastAt;

  /// The best link to each repeater there: its weaker direction in dB, or
  /// null when only its passing a post on is known.
  final Map<String, double?> repeaters;

  /// The best link of all.
  double? get best =>
      [...repeaters.values.nonNulls]
          .fold(null, (a, b) => a == null ? b : math.max(a, b));
}

class _SquareTally {
  int answered = 0, unanswered = 0, passive = 0, skipped = 0, lastAt = 0;
  bool both = false, passedOn = false;
  final repeaters = <String, double?>{};
}

/// Puts [records] in squares of [size] metres. With [repeater], only that
/// repeater's answers count, and a ping only others answered counts as one
/// it didn't.
List<SquareSummary> squaresOf(
  Iterable<WardriveRecord> records,
  int size, {
  String? repeater,
}) {
  final tallies = <MapSquare, _SquareTally>{};
  for (final r in records) {
    final replies = [
      for (final reply in r.replies)
        if (repeater == null || sameRepeater(reply.repeater, repeater)) reply,
    ];
    if (r.kind == WardriveKind.passive && replies.isEmpty) continue;
    // A trace to another repeater says nothing about this one.
    if (repeater != null && r.kind == WardriveKind.trace && replies.isEmpty) {
      continue;
    }
    final t = tallies[squareOf(r.place, size)] ??= _SquareTally();
    t.lastAt = math.max(t.lastAt, r.at);
    switch (r.kind) {
      case WardriveKind.skipped:
        t.skipped++;
      case WardriveKind.passive:
        t.passive++;
      case WardriveKind.discovery || WardriveKind.trace || WardriveKind.channel:
        if (replies.isEmpty) {
          t.unanswered++;
        } else {
          t.answered++;
          if (replies.any((x) => x.bothWays)) t.both = true;
          t.passedOn = true;
        }
    }
    for (final reply in replies) {
      final old = t.repeaters[reply.repeater];
      final now = reply.weaker;
      t.repeaters[reply.repeater] = old == null
          ? now
          : now == null
          ? old
          : math.max(old, now);
    }
  }
  return [
    for (final MapEntry(key: square, value: t) in tallies.entries)
      SquareSummary(
        square: square,
        result: t.both
            ? SquareResult.bothWays
            : t.passedOn
            ? SquareResult.repeaterOnly
            : t.passive > 0
            ? SquareResult.passive
            : t.unanswered > 0
            ? SquareResult.noAnswer
            : SquareResult.skipped,
        answered: t.answered,
        unanswered: t.unanswered,
        passive: t.passive,
        skipped: t.skipped,
        lastAt: t.lastAt,
        repeaters: t.repeaters,
      ),
  ];
}

/// How one repeater did over a drive or several.
typedef RepeaterStats = ({
  String repeater,

  /// Squares it was heard in, or heard this radio in.
  int squares,

  /// Its best and average link, the weaker direction of each, in dB.
  double? best,
  double? average,

  /// The farthest it reached, in metres, when its position is known.
  double? farthest,
});

/// What a repeater is called and where it is.
@immutable
final class KnownRepeater {
  const KnownRepeater({required this.key, required this.name, this.place});

  final String key;
  final String name;
  final LatLng? place;
}

/// The one repeater of [known] that [id] can be, or null when there is none
/// or more than one.
KnownRepeater? knownRepeater(List<KnownRepeater> known, String id) {
  final matches = {
    for (final k in known)
      if (sameRepeater(k.key, id)) k.key: k,
  };
  return matches.length == 1 ? matches.values.first : null;
}

/// Adds up each repeater in [records], the one in the most squares first.
List<RepeaterStats> repeaterStats(
  Iterable<WardriveRecord> records,
  int size, {
  List<KnownRepeater> known = const [],
}) {
  final squares = <String, Set<MapSquare>>{};
  final links = <String, List<double>>{};
  final far = <String, double>{};
  const distance = Distance(roundResult: false);
  for (final r in records) {
    for (final reply in r.replies) {
      final id = reply.repeater;
      (squares[id] ??= {}).add(squareOf(r.place, size));
      final list = links[id] ??= [];
      if (reply.weaker case final link?) list.add(link);
      if (knownRepeater(known, id)?.place case final place?) {
        final metres = distance(r.place, place);
        far[id] = math.max(far[id] ?? 0, metres);
      }
    }
  }
  final out = [
    for (final MapEntry(key: id, value: set) in squares.entries)
      (
        repeater: id,
        squares: set.length,
        best: links[id]!.isEmpty ? null : links[id]!.reduce(math.max),
        average: links[id]!.isEmpty
            ? null
            : links[id]!.reduce((a, b) => a + b) / links[id]!.length,
        farthest: far[id],
      ),
  ];
  out.sort((a, b) {
    final bySquares = b.squares.compareTo(a.squares);
    return bySquares != 0 ? bySquares : a.repeater.compareTo(b.repeater);
  });
  return out;
}

/// The repeaters the connected radio knows, for names and positions.
final knownRepeatersProvider = Provider<List<KnownRepeater>>((ref) {
  final radioKey = ref.watch(radioKeyProvider) ?? '';
  LatLng? place(double? lat, double? lon) =>
      lat == null || lon == null || (lat == 0 && lon == 0)
      ? null
      : LatLng(lat, lon);
  bool passesOn(int type) =>
      type == NodeType.repeater.value || type == NodeType.room.value;
  return {
    for (final d
        in ref.watch(discoveredProvider(radioKey)).value ??
            const <DiscoveredData>[])
      if (passesOn(d.type))
        d.publicKey.toLowerCase(): KnownRepeater(
          key: d.publicKey.toLowerCase(),
          name: d.name,
          place: place(d.latitude, d.longitude),
        ),
    for (final c
        in ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
      if (passesOn(c.type))
        c.publicKey.toLowerCase(): KnownRepeater(
          key: c.publicKey.toLowerCase(),
          name: c.name,
          place: place(c.latitude, c.longitude),
        ),
  }.values.toList();
});

/// [id] by name when it's known, else the start of its key.
String repeaterLabel(List<KnownRepeater> known, String id) =>
    knownRepeater(known, id)?.name ??
    id.substring(0, math.min(8, id.length)).toUpperCase();
