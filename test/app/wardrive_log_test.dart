import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/wardrive.dart';
import 'package:notoryx_core/data/data.dart' hide WardriveHit;

final _ridge = 'ab12cd34'.padRight(64, '0');
final _creek = 'cd56ef78'.padRight(64, '0');

WardriveRecord _at(
  double lat,
  double lon, {
  WardriveKind kind = WardriveKind.discovery,
  int at = 1000,
  List<WardriveReply> replies = const [],
  double? accuracy,
  int? noise,
  bool fromRadio = false,
}) => WardriveRecord(
  kind: kind,
  at: at,
  latitude: lat,
  longitude: lon,
  accuracy: accuracy,
  noise: noise,
  fromRadio: fromRadio,
  replies: replies,
);

WardriveReply _reply(
  String id, {
  double? there = 5,
  double? here = 3,
  int? rssi = -90,
}) => WardriveReply(repeater: id, there: there, here: here, rssi: rssi);

void main() {
  late MeshDatabase db;
  late MeshStore store;
  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
  });
  tearDown(() => db.close());

  Future<int> newDrive({int startedAt = 1000, int? endedAt}) => db
      .into(db.wardrives)
      .insert(
        WardrivesCompanion.insert(
          name: 'Drive',
          startedAt: startedAt,
          endedAt: Value(endedAt),
        ),
      );

  test('every kind of point comes back as it was saved', () async {
    final id = await newDrive();
    final log = WardriveLogWriter(store, id);
    final points = [
      _at(
        35.1,
        -83.2,
        at: 1,
        accuracy: 7,
        noise: -110,
        replies: [_reply(_ridge)],
      ),
      _at(35.1, -83.2, at: 2, fromRadio: true),
      _at(
        35.1,
        -83.2,
        at: 3,
        kind: WardriveKind.trace,
        replies: [_reply(_ridge, rssi: null)],
      ),
      _at(
        35.1,
        -83.2,
        at: 4,
        kind: WardriveKind.channel,
        replies: [_reply('ab', there: null, here: null, rssi: null)],
      ),
      _at(
        35.1,
        -83.2,
        at: 5,
        kind: WardriveKind.passive,
        replies: [_reply('cd', there: null)],
      ),
      _at(35.1, -83.2, at: 6, kind: WardriveKind.skipped),
    ];
    for (final p in points) {
      await saveWardriveRecord(db, log, p);
    }
    await log.addNoise((at: 7, dbm: -105));

    final drive = (await loadDrives(db, only: id)).single;
    expect(
      [for (final r in drive.records) (r.kind, r.at, r.fromRadio, r.noise)],
      [for (final r in points) (r.kind, r.at, r.fromRadio, r.noise)],
    );
    expect(drive.records.first.accuracy, 7);
    expect(drive.records.first.replies.single.weaker, 3);
    expect(
      drive.records[2].replies.single.rssi,
      isNull,
      reason: 'not known, and not 0 dBm',
    );
    expect(drive.records[3].replies.single.weaker, isNull);
    expect(drive.records[4].replies.single.there, isNull);
    expect(drive.noise, [(at: 7, dbm: -105)]);
    // The coverage pages read the pings measured both ways.
    expect(await db.select(db.wardrivePings).get(), hasLength(3));
    expect(await db.select(db.wardriveHits).get(), hasLength(2));
  });

  test(
    'a long drive is saved in pieces, and a broken one is skipped',
    () async {
      final id = await newDrive();
      final log = WardriveLogWriter(store, id);
      for (var i = 0; i < 95; i++) {
        await log.addNoise((at: i, dbm: -100));
      }
      final pieces = await store
          .watchSettingsWithPrefix('wardrive.log:$id:')
          .first;
      expect(pieces, hasLength(3));
      await store.saveSetting('wardrive.log:$id:00000', 'junk');
      expect((await loadDrives(db, only: id)).single.noise, hasLength(55));
    },
  );

  test('a drive cut short is ended at its last point', () async {
    final id = await newDrive();
    final other = await newDrive(startedAt: 5, endedAt: 6);
    final log = WardriveLogWriter(store, id);
    await saveWardriveRecord(db, log, _at(1, 2, at: 4000));
    await log.addNoise((at: 9000, dbm: -100));
    expect(await endCutShortDrives(db), 1);
    final drives = {for (final d in await loadDrives(db)) d.id: d};
    expect(drives[id]!.endedAt, 9000);
    expect(drives[id]!.meta!.cutShort, isTrue);
    expect(drives[id]!.records, hasLength(1));
    expect(drives[other]!.meta, isNull);
    expect(await endCutShortDrives(db), 0);
  });

  test('deleting a drive takes its log and leaves the others', () async {
    final ids = [await newDrive(), await newDrive()];
    for (final id in ids) {
      final log = WardriveLogWriter(store, id);
      await saveWardriveRecord(db, log, _at(1, 2, replies: [_reply(_ridge)]));
      await driveFileId(store, id);
    }
    await deleteWardrive(db, ids.first);
    final left = (await loadDrives(db)).single;
    expect(left.id, ids.last);
    expect(left.records.single.replies, hasLength(1));
    expect(
      await store.watchSettingsWithPrefix('wardrive.log:${ids.first}:').first,
      isEmpty,
    );
    expect(await store.setting(wardriveMetaSetting(ids.first)), isNull);
  });

  test('a drive keeps the name it got in files', () async {
    final id = await newDrive();
    final name = await driveFileId(store, id);
    expect(name, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(await driveFileId(store, id), name);
  });

  group('squares', () {
    test('are the size they say, wherever they are', () {
      const distance = Distance(roundResult: false);
      for (final p in const [
        LatLng(0.001, 0.001),
        LatLng(35.3, -83.8),
        LatLng(-45, 170),
        LatLng(69, 20),
      ]) {
        for (final size in [100, 300]) {
          final s = squareOf(p, size);
          final c = squareCorners(s);
          expect(distance(c[0], c[1]), closeTo(size, size * 0.02));
          expect(distance(c[1], c[2]), closeTo(size, size * 0.02));
          expect(p.latitude, inInclusiveRange(c[0].latitude, c[2].latitude));
          expect(p.longitude, inInclusiveRange(c[0].longitude, c[2].longitude));
        }
      }
    });

    test('show the best thing found in them', () {
      SquareResult of(List<WardriveRecord> r) =>
          squaresOf(r, 300).single.result;
      final none = _at(35, -83);
      final skipped = _at(35, -83, kind: WardriveKind.skipped);
      final passive = _at(
        35,
        -83,
        kind: WardriveKind.passive,
        replies: [_reply('ab', there: null)],
      );
      final relayed = _at(
        35,
        -83,
        kind: WardriveKind.channel,
        replies: [_reply('ab', there: null, here: null)],
      );
      final both = _at(35, -83, replies: [_reply(_ridge)]);
      expect(of([skipped]), SquareResult.skipped);
      expect(of([skipped, none]), SquareResult.noAnswer);
      expect(of([none, passive]), SquareResult.passive);
      expect(of([passive, relayed]), SquareResult.repeaterOnly);
      expect(of([relayed, both, none]), SquareResult.bothWays);
    });

    test('add up what happened, with the best link of each repeater', () {
      final s = squaresOf([
        _at(35, -83, at: 5, replies: [_reply(_ridge, there: 1)]),
        _at(35, -83, at: 9, replies: [_reply(_ridge, there: 2)]),
        _at(35, -83, at: 7),
        _at(35, -83, at: 8, kind: WardriveKind.skipped),
      ], 300).single;
      expect((s.answered, s.unanswered, s.passive, s.skipped), (2, 1, 0, 1));
      expect(s.lastAt, 9);
      expect(s.repeaters, {_ridge: 2});
      expect(s.best, 2);
    });

    test('with one repeater, an answer from another is none from it', () {
      final records = [
        _at(35, -83, replies: [_reply(_creek)]),
        _at(36, -83, kind: WardriveKind.trace, replies: [_reply(_creek)]),
        _at(37, -83, replies: [_reply(_ridge), _reply(_creek)]),
      ];
      final squares = squaresOf(records, 300, repeater: _ridge);
      expect(
        [for (final s in squares) s.result],
        [SquareResult.noAnswer, SquareResult.bothWays],
      );
      expect(squares.last.repeaters.keys, [_ridge]);
    });
  });

  test('statistics: squares, best and average link, farthest', () {
    final stats = repeaterStats(
      [
        _at(35, -83, replies: [_reply(_ridge, there: 1), _reply('99')]),
        _at(35.01, -83, replies: [_reply(_ridge, there: -5)]),
        _at(35.01, -83, replies: [_reply(_ridge, there: null, here: null)]),
      ],
      300,
      known: [
        NamedRepeater(
          key: _ridge,
          name: 'Ridge Relay',
          place: const LatLng(35, -83),
        ),
      ],
    );
    expect([for (final s in stats) s.repeater], [_ridge, '99']);
    final ridge = stats.first;
    expect((ridge.squares, ridge.best, ridge.average), (2, 1, -2));
    expect(ridge.farthest, closeTo(1110, 10));
    expect(stats.last.farthest, isNull);
  });

  test('a short id only names a repeater when just one fits', () {
    final known = [
      NamedRepeater(key: _ridge, name: 'Ridge Relay'),
      NamedRepeater(key: 'abff'.padRight(64, '0'), name: 'Creek Relay'),
    ];
    expect(knownRepeater(known, 'ab12')?.name, 'Ridge Relay');
    expect(knownRepeater(known, 'ab'), isNull);
    expect(repeaterLabel(known, 'ab'), 'AB');
    expect(repeaterLabel(known, _ridge), 'Ridge Relay');
  });
}
