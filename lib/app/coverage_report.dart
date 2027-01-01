/// Signed coverage reports: a file of hexagon readings that anyone can check
/// came from one phone's coverage key and was not changed since. A signature
/// shows who made a reading, not that it is true.
library;

import 'language.dart';

import 'dart:convert';
import 'dart:isolate';

import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'coverage_share.dart';

/// The name a report is saved under.
const coverageReportFileName = 'notoryx-coverage-report.json';

/// The largest report read, in characters.
const coverageReportMaxLength = 8 * 1024 * 1024;

/// The most hexagon readings read from one report.
const coverageReportMaxCells = 20000;

/// How far ahead of this phone's clock a reading may be.
const coverageReportClockSlack = Duration(minutes: 5);

/// The bytes signed for the report as a whole, so that its key, its time and
/// its list of readings can't be changed either.
@visibleForTesting
Uint8List reportSigningBytes(Map<String, Object?> report) => Uint8List.fromList(
  utf8.encode(
    '$coverageSignedFormat report\n'
    '${canonicalJson(Map.of(report)..remove('sig'))}',
  ),
);

/// [readings] as a signed report. Each hexagon is signed on its own, the
/// same way as in an upload, and then the whole report is.
String makeCoverageReport(
  List<CoverageBucket> readings, {
  required CoverageKey key,
  required DateTime created,
}) {
  final report = <String, Object?>{
    'format': coverageSignedFormat,
    'resolution': coverageResolution,
    'key': key.publicBase64,
    'created': isoUtc(created),
    'cells': [
      for (final c in uploadCells(readings, CoveragePrivacy.live, key: key))
        c.json,
    ],
  };
  report['sig'] = key.sign(reportSigningBytes(report));
  return jsonEncode(report);
}

/// Why a text can't be checked as a report at all.
enum CoverageReportProblem {
  /// Not a coverage report, or not one this app reads.
  notReport,
  tooBig,

  /// It names no usable key, as an anonymous upload doesn't.
  noKey,
}

/// Why one reading in a report was turned down.
enum CoverageRejection { unreadable, signature, signal, count, time, repeated }

/// What checking a report found.
@immutable
final class CoverageReportCheck {
  const CoverageReportCheck({
    required this.publicKey,
    required this.created,
    required this.accepted,
    required this.rejected,
    required this.whole,
  });

  /// The signer's public key, base64.
  final String publicKey;
  final DateTime created;

  /// How many readings passed every test.
  final int accepted;

  /// How many didn't, by the first test they failed.
  final Map<CoverageRejection, int> rejected;

  /// Whether the signature over the whole report is right. Null when it has
  /// none, as in reports from other versions.
  final bool? whole;

  int get rejectedCount => rejected.values.fold(0, (a, b) => a + b);
}

/// What [checkCoverageReport] gives: a check, or why there is none.
typedef CoverageReportResult = ({
  CoverageReportCheck? check,
  CoverageReportProblem? problem,
});

/// A short form of a public key (base64) for comparing by eye: its first 8
/// bytes in groups of four letters.
String coverageFingerprint(String publicBase64) {
  final bytes = base64.decode(publicBase64);
  final hex = [
    for (final b in bytes.take(8)) b.toRadixString(16).padLeft(2, '0'),
  ].join().toUpperCase();
  return [
    for (var i = 0; i < hex.length; i += 4)
      hex.substring(i, i + 4 > hex.length ? hex.length : i + 4),
  ].join(' ');
}

List<int>? _base64(Object? text, int length) {
  if (text is! String) return null;
  try {
    final bytes = base64.decode(base64.normalize(text.trim()));
    return bytes.length == length ? bytes : null;
  } on FormatException {
    return null;
  }
}

DateTime? _time(Object? text) =>
    text is String ? DateTime.tryParse(text)?.toUtc() : null;

final _cellId = RegExp(r'^[0-9a-f]{15}$');
final _repeaterIdShape = RegExp(r'^([0-9a-f]{2}){1,32}$');

/// Checks a report (or the body of a signed upload) against the signer's key
/// it names, reading by reading.
CoverageReportResult checkCoverageReport(String text, DateTime now) {
  CoverageReportResult no(CoverageReportProblem p) => (check: null, problem: p);
  if (text.length > coverageReportMaxLength) {
    return no(CoverageReportProblem.tooBig);
  }
  final Object? json;
  try {
    json = jsonDecode(text.trim());
  } on FormatException {
    return no(CoverageReportProblem.notReport);
  }
  if (json is! Map<String, Object?>) return no(CoverageReportProblem.notReport);
  final cells = json['cells'];
  if ((json['format'] != coverageSignedFormat &&
          json['format'] != coverageUploadFormat) ||
      json['resolution'] != coverageResolution ||
      cells is! List<Object?>) {
    return no(CoverageReportProblem.notReport);
  }
  if (cells.length > coverageReportMaxCells) {
    return no(CoverageReportProblem.tooBig);
  }
  final keyBytes = _base64(json['key'], 32);
  if (keyBytes == null) return no(CoverageReportProblem.noKey);
  final created = _time(json['created']);
  if (created == null) return no(CoverageReportProblem.notReport);

  final key = ed.PublicKey(keyBytes);
  final latest = now.toUtc().add(coverageReportClockSlack);
  final seen = <String>{};
  final rejected = <CoverageRejection, int>{};
  var accepted = 0;
  for (final c in cells) {
    final why = _checkCell(c, key, created, latest, seen);
    if (why == null) {
      accepted++;
    } else {
      rejected[why] = (rejected[why] ?? 0) + 1;
    }
  }

  // Only this app's reports are signed as a whole; uploads are signed in
  // their headers, which a pasted body doesn't have.
  final Map<String, Object?> report = json;
  bool? whole;
  if (json.containsKey('sig')) {
    final sig = _base64(json['sig'], 64);
    whole = sig != null && _verify(key, () => reportSigningBytes(report), sig);
  }
  return (
    check: CoverageReportCheck(
      publicKey: base64.encode(keyBytes),
      created: created,
      accepted: accepted,
      rejected: rejected,
      whole: whole,
    ),
    problem: null,
  );
}

bool _verify(ed.PublicKey key, Uint8List Function() bytes, List<int> sig) {
  try {
    return ed.verify(key, bytes(), Uint8List.fromList(sig));
  } on Object {
    return false; // a key or a value no signature can be right for
  }
}

CoverageRejection? _checkCell(
  Object? cell,
  ed.PublicKey key,
  DateTime created,
  DateTime latest,
  Set<String> seen,
) {
  if (cell is! Map<String, Object?>) return CoverageRejection.unreadable;
  final id = cell['cell'];
  final at = _time(cell['time']);
  final count = cell['count'];
  final snr = cell['best_snr'];
  final rssi = cell['best_rssi'];
  final repeaters = cell['repeaters'];
  if (id is! String ||
      !_cellId.hasMatch(id) ||
      at == null ||
      count is! num ||
      snr is! num ||
      rssi is! num ||
      repeaters is! List<Object?>) {
    return CoverageRejection.unreadable;
  }
  final heard = <num>[];
  for (final r in repeaters) {
    if (r is! Map ||
        r['id'] is! String ||
        !_repeaterIdShape.hasMatch(r['id'] as String) ||
        r['snr'] is! num) {
      return CoverageRejection.unreadable;
    }
    heard.add(r['snr'] as num);
  }
  final sig = _base64(cell['sig'], 64);
  if (sig == null || !_verify(key, () => cellSigningBytes(cell), sig)) {
    return CoverageRejection.signature;
  }
  bool snrOk(num v) => v >= -40 && v <= 30;
  if (!snrOk(snr) || !heard.every(snrOk) || rssi < -160 || rssi > 0) {
    return CoverageRejection.signal;
  }
  if (count < 1) return CoverageRejection.count;
  if (at.isAfter(created) || at.isAfter(latest)) return CoverageRejection.time;
  if (!seen.add('$id@${at.millisecondsSinceEpoch}')) {
    return CoverageRejection.repeated;
  }
  return null;
}

/// Does heavy work away from the screen's own thread.
typedef CoverageWork = Future<T> Function<T>(T Function() work);

/// Signing and checking thousands of readings takes long enough to freeze
/// the screen, so both go through this. Tests replace it to work on the spot.
final coverageWorkProvider = Provider<CoverageWork>((ref) => _workAway);

// Browsers have no other thread; there the screen at least gets to show
// that it's busy first.
Future<T> _workAway<T>(T Function() work) =>
    kIsWeb ? Future(work) : Isolate.run(work);

// These two stand on their own so that nothing but what they are given
// travels to the other thread.

/// [makeCoverageReport] through [work].
Future<String> makeCoverageReportAway(
  CoverageWork work,
  List<CoverageBucket> readings, {
  required CoverageKey key,
  required DateTime created,
}) => work(() => makeCoverageReport(readings, key: key, created: created));

/// [checkCoverageReport] through [work].
Future<CoverageReportResult> checkCoverageReportAway(
  CoverageWork work,
  String text,
  DateTime now,
) => work(() => checkCoverageReport(text, now));

/// Saves a coverage file. Gives whether it was saved. Tests replace this.
final coverageFileSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              await FilePicker.saveFile(
                fileName: name,
                bytes: bytes,
                dialogTitle: ref.read(appL10nProvider).pdevSaveFile,
              ) !=
              null,
    );

/// Asks for a report file and gives its text, or null if the person backed
/// out. Tests replace this.
final coverageReportPickerProvider = Provider<Future<String?> Function()>(
  (ref) => () async {
    final file = await FilePicker.pickFile(
      dialogTitle: ref.read(appL10nProvider).pdevChooseFile,
    );
    if (file == null) return null;
    // Too big to be one; the check says so without reading it all.
    if ((await file.length() ?? 0) > coverageReportMaxLength) {
      return ' ' * (coverageReportMaxLength + 1);
    }
    return utf8.decode(await file.readAsBytes(), allowMalformed: true);
  },
);
