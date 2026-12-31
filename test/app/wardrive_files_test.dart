import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/wardrive.dart';
import 'package:notoryx_core/app/wardrive_files.dart';
import 'package:notoryx_core/data/data.dart' hide WardriveHit;

final _ridge = 'ab12cd34'.padRight(64, '0');
final _start = DateTime.utc(2026, 12, 31, 10, 15).millisecondsSinceEpoch;

final _drive = DriveData(
  id: 1,
  name: 'Ridge <loop> & back',
  startedAt: _start,
  endedAt: _start + 60000,
  records: [
    WardriveRecord(
      kind: WardriveKind.discovery,
      at: _start,
      latitude: 35.1,
      longitude: -83.2,
      accuracy: 6,
      noise: -108,
      replies: [
        WardriveReply(repeater: _ridge, there: 5.25, here: -3.5, rssi: -97),
        const WardriveReply(repeater: 'cd', there: 1, here: 2),
      ],
    ),
    WardriveRecord(
      kind: WardriveKind.channel,
      at: _start + 1000,
      latitude: 35.2,
      longitude: -83.2,
      fromRadio: true,
      replies: const [WardriveReply(repeater: 'ab')],
    ),
    WardriveRecord(
      kind: WardriveKind.passive,
      at: _start + 2000,
      latitude: 35.3,
      longitude: -83.2,
      replies: const [WardriveReply(repeater: 'ef', here: -7, rssi: -120)],
    ),
    WardriveRecord(
      kind: WardriveKind.skipped,
      at: _start + 3000,
      latitude: 35.4,
      longitude: -83.2,
    ),
    WardriveRecord(
      kind: WardriveKind.trace,
      at: _start + 4000,
      latitude: 35.5,
      longitude: -83.2,
    ),
  ],
  noise: [(at: _start, dbm: -108), (at: _start + 10000, dbm: -99)],
);

Uint8List _bytes(Object? json) => utf8.encode(jsonEncode(json));

void main() {
  late MeshDatabase db;
  setUp(() => db = MeshDatabase.inMemory());
  tearDown(() => db.close());

  Future<DriveImport> read(Uint8List bytes) =>
      importDrive(db, bytes, name: (_) => 'Unnamed');

  Map<String, Object?> geoJson() =>
      jsonDecode(wardriveGeoJson(_drive, 'abc123')) as Map<String, Object?>;

  test('files are named for the start in UTC', () {
    expect(
      wardriveFileName(_drive, WardriveFormat.geoJson),
      'notoryx-wardrive-20261231T101500Z.geojson',
    );
  });

  test('CSV: a row for each repeater, times in UTC', () {
    final rows = const LineSplitter().convert(wardriveCsv(_drive));
    expect(
      rows.first,
      'time_utc,latitude,longitude,kind,accuracy_m,noise_dbm,repeater,'
      'snr_there_db,snr_here_db,rssi_here_dbm,position_from',
    );
    expect(rows, hasLength(1 + 6));
    expect(
      rows[1],
      '2026-12-31T10:15:00.000Z,35.1,-83.2,discovery,6.0,-108,$_ridge,'
      '5.25,-3.5,-97,phone',
    );
    expect(rows[3], endsWith(',channel,,,ab,,,,radio'));
    expect(rows.last, endsWith(',trace,,,,,,,phone'));
  });

  test('GPX: a waypoint for each point and one track', () {
    final gpx = wardriveGpx(_drive);
    expect(gpx, contains('<gpx version="1.1"'));
    expect('<wpt '.allMatches(gpx), hasLength(5));
    expect('<trk>'.allMatches(gpx), hasLength(1));
    expect('<trkpt '.allMatches(gpx), hasLength(5));
    expect(gpx, contains('<time>2026-12-31T10:15:00.000Z</time>'));
    expect(gpx, contains('<name>Ridge &lt;loop&gt; &amp; back</name>'));
    expect(gpx, contains('position from the radio'));
  });

  test('KML: the four colours, and nothing where nothing was sent', () {
    final kml = wardriveKml(_drive);
    expect(
      [
        for (final m in RegExp('<styleUrl>(.*?)</styleUrl>').allMatches(kml))
          m[1],
      ],
      ['#both', '#there', '#heard', '#none'],
    );
    expect('<Style id='.allMatches(kml), hasLength(4));
    expect(kml, contains('<coordinates>-83.2,35.1</coordinates>'));
    expect(kml, isNot(contains('<loop>')));
  });

  test('GeoJSON comes back the same, once', () async {
    final bytes = utf8.encode(wardriveGeoJson(_drive, 'abc123'));
    final first = await read(bytes);
    expect(first, isA<DriveImported>());
    first as DriveImported;
    expect((first.points, first.left), (5, 0));
    final back = (await loadDrives(db, only: first.drive)).single;
    expect(back.name, _drive.name);
    expect(back.meta!.imported, isTrue);
    expect(wardriveGeoJson(back, 'abc123'), utf8.decode(bytes));

    final again = await read(bytes);
    expect((again as DriveNotImported).problem, WardriveFileProblem.already);
    expect(await db.select(db.wardrives).get(), hasLength(1));
  });

  test('a drive exported here is recognised here too', () async {
    final store = MeshStore(db);
    final id = await saveImportedDrive(
      db,
      name: 'Mine',
      fileId: 'mine',
      startedAt: _start,
      endedAt: _start,
      records: const [],
      noise: const [],
    );
    final drive = (await loadDrives(db, only: id)).single;
    final text = wardriveGeoJson(drive, await driveFileId(store, id));
    final result = await read(utf8.encode(text));
    expect((result as DriveNotImported).problem, WardriveFileProblem.already);
  });

  test('times may be milliseconds, and kinds left out', () async {
    final j = geoJson()
      ..['startedAt'] = _start
      ..remove('name')
      ..remove('endedAt');
    final result = await read(_bytes(j));
    final d = (await loadDrives(
      db,
      only: (result as DriveImported).drive,
    )).single;
    expect(d.name, 'Unnamed');
    expect(d.startedAt, _start);
    expect(d.records.first.kind, WardriveKind.discovery);
    expect(d.endedAt, _start + 4000);
  });

  test('other files are refused and nothing is saved', () async {
    for (final bad in [
      utf8.encode('not json'),
      _bytes([1, 2]),
      _bytes({'type': 'FeatureCollection', 'features': <Object>[]}),
      _bytes(geoJson()..['id'] = 5),
      _bytes(geoJson()..['startedAt'] = 'yesterday'),
      _bytes(geoJson()..['features'] = 'none'),
      Uint8List.fromList([0xFF, 0xFE, 0]),
    ]) {
      final result = await read(bad);
      expect(
        (result as DriveNotImported).problem,
        WardriveFileProblem.notADrive,
      );
    }
    final big = await read(Uint8List(maxDriveFile + 1));
    expect((big as DriveNotImported).problem, WardriveFileProblem.tooBig);
    expect(await db.select(db.wardrives).get(), isEmpty);
  });

  test('broken points are left out and counted', () async {
    final j = geoJson();
    final features = (j['features']! as List<Object?>)
        .cast<Map<String, Object?>>();
    (features[0]['geometry']! as Map)['coordinates'] = [200, 35];
    (features[1]['properties']! as Map)['kind'] = 'teleport';
    (features[2]['properties']! as Map)['replies'] = [
      {'prefix': '=cmd()', 'snrHere': 1},
      {'prefix': 'ef', 'snrHere': 'loud', 'rssiHere': -9999},
      7,
    ];
    final file = readWardriveGeoJson(jsonEncode(j))!;
    expect(file.left, 2);
    final reply = file.records.first.replies.single;
    expect((reply.repeater, reply.here, reply.rssi), ('ef', null, null));
  });

  test('more points than a drive holds are left out', () {
    final j = geoJson();
    final one = (j['features']! as List<Object?>)[4];
    j['features'] = List.filled(maxDrivePings + 3, one);
    final file = readWardriveGeoJson(jsonEncode(j))!;
    expect((file.records.length, file.left), (maxDrivePings, 3));
  });

  test('a large file is read off the main thread', () async {
    final j = geoJson();
    final one = (j['features']! as List<Object?>).first;
    j['features'] = List.filled(500, one);
    final bytes = _bytes(j);
    expect(bytes.length, greaterThan(100000));
    expect((await read(bytes) as DriveImported).points, 500);
  });

  test('no room: nothing is deleted to make some', () async {
    for (var i = 0; i < maxDrives; i++) {
      await db
          .into(db.wardrives)
          .insert(WardrivesCompanion.insert(name: '$i', startedAt: i));
    }
    final result = await read(_bytes(geoJson()));
    expect((result as DriveNotImported).problem, WardriveFileProblem.full);
    expect(await db.select(db.wardrives).get(), hasLength(maxDrives));
  });
}
