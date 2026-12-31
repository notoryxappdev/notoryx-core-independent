/// Wardrives as files: GPX, KML and CSV to look at elsewhere, and GeoJSON,
/// which this app can read back.
///
/// Times are UTC with a zone. Everything read is counted and measured
/// first, so no file can fill the phone.
library;

import 'dart:convert';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'saved_networks.dart' show csvField, xmlText;
import 'wardrive_log.dart';

/// The largest file that is read, in bytes.
const maxDriveFile = 8 * 1024 * 1024;

/// How many repeaters one point of a file may name.
const maxFileReplies = 64;

enum WardriveFormat {
  geoJson('geojson'),
  gpx('gpx'),
  kml('kml'),
  csv('csv');

  const WardriveFormat(this.extension);

  final String extension;
}

String _utc(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

/// "notoryx-wardrive-20261231T101500Z.csv", from when the drive started.
String wardriveFileName(DriveData drive, WardriveFormat format) {
  final start = _utc(drive.startedAt)
      .replaceAll(RegExp(r'\.\d+'), '')
      .replaceAll(RegExp('[-:]'), '');
  return 'notoryx-wardrive-$start.${format.extension}';
}

/// [drive] as text in [format]. [fileId] names it in GeoJSON.
String wardriveFile(
  DriveData drive,
  WardriveFormat format, {
  required String fileId,
}) => switch (format) {
  WardriveFormat.geoJson => wardriveGeoJson(drive, fileId),
  WardriveFormat.gpx => wardriveGpx(drive),
  WardriveFormat.kml => wardriveKml(drive),
  WardriveFormat.csv => wardriveCsv(drive),
};

String _about(WardriveRecord r) => [
  _utc(r.at),
  if (r.accuracy case final a?) 'accuracy ${a.round()} m',
  if (r.fromRadio) 'position from the radio',
  if (r.noise case final n?) 'noise $n dBm',
  for (final reply in r.replies)
    [
      reply.repeater.toUpperCase(),
      if (reply.there case final snr?) 'there $snr dB',
      if (reply.here case final snr?) 'here $snr dB',
      if (reply.rssi case final rssi?) '$rssi dBm',
    ].join(' '),
].join('; ');

@visibleForTesting
String wardriveGpx(DriveData drive) {
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<gpx version="1.1" creator="NOTORYX Independent" '
      'xmlns="http://www.topografix.com/GPX/1/1">',
    );
  for (final r in drive.records) {
    out
      ..writeln('  <wpt lat="${r.latitude}" lon="${r.longitude}">')
      ..writeln('    <time>${_utc(r.at)}</time>')
      ..writeln('    <name>${r.kind.name}</name>')
      ..writeln('    <desc>${xmlText(_about(r))}</desc>')
      ..writeln('  </wpt>');
  }
  out
    ..writeln('  <trk>')
    ..writeln('    <name>${xmlText(drive.name)}</name>')
    ..writeln('    <trkseg>');
  for (final r in drive.records) {
    out.writeln(
      '      <trkpt lat="${r.latitude}" lon="${r.longitude}">'
      '<time>${_utc(r.at)}</time></trkpt>',
    );
  }
  out
    ..writeln('    </trkseg>')
    ..writeln('  </trk>')
    ..writeln('</gpx>');
  return out.toString();
}

/// Which of the four colours a point has. KML writes them as opacity, blue,
/// green, red.
const _kmlColors = {
  'both': 'ff739e00',
  'there': 'ffb2a800',
  'heard': 'ffe1660d',
  'none': 'ff2f2fd3',
};

String _kmlStyle(WardriveRecord r) => r.replies.isEmpty
    ? 'none'
    : r.kind == WardriveKind.passive
    ? 'heard'
    : r.replies.any((x) => x.bothWays)
    ? 'both'
    : 'there';

@visibleForTesting
String wardriveKml(DriveData drive) {
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<kml xmlns="http://www.opengis.net/kml/2.2">')
    ..writeln('  <Document>')
    ..writeln('    <name>${xmlText(drive.name)}</name>');
  for (final MapEntry(key: id, value: color) in _kmlColors.entries) {
    out.writeln(
      '    <Style id="$id"><IconStyle><color>$color</color></IconStyle>'
      '</Style>',
    );
  }
  for (final r in drive.records) {
    // A place that wasn't tried has no result to colour.
    if (r.kind == WardriveKind.skipped) continue;
    out
      ..writeln('    <Placemark>')
      ..writeln('      <name>${r.kind.name}</name>')
      ..writeln('      <description>${xmlText(_about(r))}</description>')
      ..writeln(
        '      <TimeStamp><when>${_utc(r.at)}</when></TimeStamp>',
      )
      ..writeln('      <styleUrl>#${_kmlStyle(r)}</styleUrl>')
      ..writeln(
        '      <Point><coordinates>${r.longitude},${r.latitude}'
        '</coordinates></Point>',
      )
      ..writeln('    </Placemark>');
  }
  out
    ..writeln('  </Document>')
    ..writeln('</kml>');
  return out.toString();
}

@visibleForTesting
String wardriveCsv(DriveData drive) {
  final out = StringBuffer(
    'time_utc,latitude,longitude,kind,accuracy_m,noise_dbm,repeater,'
    'snr_there_db,snr_here_db,rssi_here_dbm,position_from\r\n',
  );
  for (final r in drive.records) {
    // One row for each repeater, and one for a point with none.
    for (final reply in r.replies.isEmpty ? [null] : r.replies) {
      out
        ..write(
          [
            _utc(r.at),
            r.latitude,
            r.longitude,
            r.kind.name,
            r.accuracy ?? '',
            r.noise ?? '',
            csvField(reply?.repeater ?? ''),
            reply?.there ?? '',
            reply?.here ?? '',
            reply?.rssi ?? '',
            r.fromRadio ? 'radio' : 'phone',
          ].join(','),
        )
        ..write('\r\n');
    }
  }
  return out.toString();
}

@visibleForTesting
String wardriveGeoJson(DriveData drive, String fileId) => jsonEncode({
  'type': 'FeatureCollection',
  'notoryx_wardrive': 1,
  'id': fileId,
  'name': drive.name,
  'startedAt': _utc(drive.startedAt),
  'endedAt': _utc(
    drive.endedAt ?? drive.records.lastOrNull?.at ?? drive.startedAt,
  ),
  'noise': [
    for (final n in drive.noise) {'at': _utc(n.at), 'dbm': n.dbm},
  ],
  'features': [
    for (final r in drive.records)
      {
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [r.longitude, r.latitude],
        },
        'properties': {
          'at': _utc(r.at),
          if (r.kind != WardriveKind.discovery) 'kind': r.kind.name,
          'acc': ?r.accuracy,
          'nf': ?r.noise,
          if (r.fromRadio) 'source': 'radio',
          'replies': [
            for (final reply in r.replies)
              {
                'prefix': reply.repeater,
                'snrThere': ?reply.there,
                'snrHere': ?reply.here,
                'rssiHere': ?reply.rssi,
              },
          ],
        },
      },
  ],
});

/// Why a file wasn't taken in.
enum WardriveFileProblem { tooBig, notADrive, already, full }

/// A drive read from a file, not saved yet.
@immutable
final class DriveFile {
  const DriveFile({
    required this.id,
    required this.name,
    required this.startedAt,
    required this.endedAt,
    required this.records,
    required this.noise,
    required this.left,
  });

  final String id;

  /// What it was called; empty when the file doesn't say.
  final String name;
  final int startedAt;
  final int endedAt;
  final List<WardriveRecord> records;
  final List<NoiseReading> noise;

  /// Points left out: broken ones, and those over what a drive holds.
  final int left;
}

/// Reads a GeoJSON drive, or gives null when [text] isn't one.
DriveFile? readWardriveGeoJson(String text) {
  try {
    final root = jsonDecode(text);
    if (root is! Map || root['notoryx_wardrive'] != 1) return null;
    final (id, start, features) = (
      root['id'],
      _time(root['startedAt']),
      root['features'],
    );
    if (id is! String ||
        id.isEmpty ||
        id.length > 64 ||
        start == null ||
        features is! List) {
      return null;
    }
    final records = <WardriveRecord>[];
    var pings = 0, passive = 0, skipped = 0, left = 0;
    for (final f in features) {
      final r = _record(f);
      final room =
          r != null &&
          switch (r.kind) {
            WardriveKind.passive => passive++ < maxDrivePassive,
            WardriveKind.skipped => skipped++ < maxDriveSkipped,
            _ => pings++ < maxDrivePings,
          };
      if (room) {
        records.add(r);
      } else {
        left++;
      }
    }
    records.sort((a, b) => a.at.compareTo(b.at));
    final noise = <NoiseReading>[
      if (root['noise'] case final List<Object?> list)
        for (final n in list.take(maxDriveNoise))
          if (n case {'at': final Object at, 'dbm': final num dbm})
            if (_time(at) case final ms? when dbm.isFinite && dbm.abs() <= 200)
              (at: ms, dbm: dbm.round()),
    ];
    final name = root['name'];
    final end = _time(root['endedAt']) ?? records.lastOrNull?.at ?? start;
    return DriveFile(
      id: id,
      name: name is String
          ? String.fromCharCodes(name.trim().runes.take(60))
          : '',
      startedAt: start,
      endedAt: end < start ? start : end,
      records: records,
      noise: noise,
      left: left,
    );
  } on Object {
    return null;
  }
}

/// A time in a file as Unix milliseconds: ISO text, or milliseconds. Text
/// with no zone is read as this phone's time, the way older files meant it.
int? _time(Object? value) => switch (value) {
  final int ms when ms >= 0 && ms < 8640000000000000 => ms,
  final String iso => DateTime.tryParse(iso)?.millisecondsSinceEpoch,
  _ => null,
};

WardriveRecord? _record(Object? feature) {
  if (feature case {
    'geometry': {'coordinates': [final num lon, final num lat, ...]},
    'properties': final Map<Object?, Object?> p,
  }) {
    final at = _time(p['at']);
    final kind = p['kind'] == null
        ? WardriveKind.discovery
        : WardriveKind.byName(p['kind']);
    if (at == null ||
        kind == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180) {
      return null;
    }
    double? number(Object? v, double most) =>
        v is num && v.isFinite && v.abs() <= most ? v.toDouble() : null;
    return WardriveRecord(
      kind: kind,
      at: at,
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
      accuracy: number(p['acc'], 100000)?.abs(),
      noise: number(p['nf'], 200)?.round(),
      fromRadio: p['source'] == 'radio',
      replies: [
        if (p['replies'] case final List<Object?> replies)
          for (final r in replies.take(maxFileReplies))
            if (r case {'prefix': final String prefix}
                when _hexId.hasMatch(prefix))
              WardriveReply(
                repeater: prefix.toLowerCase(),
                there: number(r['snrThere'], 100),
                here: number(r['snrHere'], 100),
                rssi: number(r['rssiHere'], 200)?.round(),
              ),
      ],
    );
  }
  return null;
}

final _hexId = RegExp(r'^([0-9a-fA-F]{2}){1,32}$');

/// What importing did: a new drive, or why not.
sealed class DriveImport {
  const DriveImport();
}

final class DriveImported extends DriveImport {
  const DriveImported({
    required this.drive,
    required this.points,
    required this.left,
  });

  final int drive;
  final int points;

  /// Points that were left out.
  final int left;
}

final class DriveNotImported extends DriveImport {
  const DriveNotImported(this.problem);

  final WardriveFileProblem problem;
}

/// Reads a drive from the [bytes] of a file and saves it. A drive that is
/// here already, by its id and start, is left alone. [name] names one whose
/// file doesn't.
Future<DriveImport> importDrive(
  MeshDatabase db,
  Uint8List bytes, {
  required String Function(DateTime startedAt) name,
}) async {
  if (bytes.length > maxDriveFile) {
    return const DriveNotImported(WardriveFileProblem.tooBig);
  }
  DriveFile? read() =>
      readWardriveGeoJson(utf8.decode(bytes, allowMalformed: true));
  final file = bytes.length < 100000 ? read() : await _readAway(bytes);
  if (file == null) {
    return const DriveNotImported(WardriveFileProblem.notADrive);
  }
  final saved = await db.select(db.wardrives).get();
  final store = MeshStore(db);
  for (final d in saved) {
    if (d.startedAt != file.startedAt) continue;
    final meta = WardriveMeta.decode(
      await store.setting(wardriveMetaSetting(d.id)),
    );
    if (meta?.id == file.id) {
      return const DriveNotImported(WardriveFileProblem.already);
    }
  }
  if (saved.length >= maxDrives) {
    return const DriveNotImported(WardriveFileProblem.full);
  }
  final drive = await saveImportedDrive(
    db,
    name: file.name.isEmpty
        ? name(DateTime.fromMillisecondsSinceEpoch(file.startedAt))
        : file.name,
    fileId: file.id,
    startedAt: file.startedAt,
    endedAt: file.endedAt,
    records: file.records,
    noise: file.noise,
  );
  return DriveImported(
    drive: drive,
    points: file.records.length,
    left: file.left,
  );
}

Future<DriveFile?> _readAway(Uint8List bytes) => Isolate.run(
  () => readWardriveGeoJson(utf8.decode(bytes, allowMalformed: true)),
);

/// Asks where to save a file and says whether it was. Tests replace this.
final wardriveFileSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              await FilePicker.saveFile(fileName: name, bytes: bytes) != null,
    );

/// Asks for a file and gives its bytes, or null if the person backed out.
/// One over [maxDriveFile] comes back unread as one byte more than that, so
/// it's refused. Tests replace this.
final wardriveFilePickerProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => () async {
    final file = await FilePicker.pickFile();
    if (file == null) return null;
    if ((await file.length() ?? 0) > maxDriveFile) {
      return Uint8List(maxDriveFile + 1);
    }
    return file.readAsBytes();
  },
);
