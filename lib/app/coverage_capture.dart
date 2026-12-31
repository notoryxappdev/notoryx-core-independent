/// Coverage capture: a session that notes every advert the radio hears,
/// from whom, how well, and where the phone was, to look at, export or
/// compare later. Sends nothing.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'coverage_sharing.dart';
import 'node_journal.dart' show advertIn;
import 'radio_connector.dart';
import 'safety.dart';
import 'range_rings.dart' show metresBetween;

/// The settings key of the list of sessions, and the start of the key each
/// session's observations are under.
const captureIndexKey = 'coverage_captures';
const captureDataPrefix = 'coverage_capture:';

/// How many sessions are kept, and how many observations one can hold.
const captureSessionsMax = 20;
const captureObservationsMax = 3000;

/// How long after a change a running session is saved.
const captureSaveDelay = Duration(seconds: 1);

/// How often the radio is asked for its noise floor while capturing. It
/// costs no airtime.
const captureNoiseEvery = Duration(minutes: 1);

/// How old the phone's position may be to say where something was heard.
const captureFixMaxAge = Duration(minutes: 1);

/// What [CaptureObservation.positionSource] can say.
const capturePhone = 'phone';
const captureRadio = 'radio';

/// One advert heard while capturing.
@immutable
final class CaptureObservation {
  const CaptureObservation({
    required this.at,
    required this.nodeKey,
    required this.nodeName,
    required this.nodeType,
    required this.pathLength,
    required this.pathHex,
    this.nodeLatitude,
    this.nodeLongitude,
    this.recorderLatitude,
    this.recorderLongitude,
    this.positionSource,
    required this.rssi,
    required this.snr,
    this.noiseFloor,
    this.noiseAgeMs,
    this.frequencyKhz,
    this.bandwidthHz,
    this.spreadingFactor,
    this.codingRate,
    required this.transport,
  });

  /// Reads a saved observation, or gives null if [j] isn't one.
  static CaptureObservation? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = j['timestamp'] is String
        ? DateTime.tryParse(j['timestamp'] as String)
        : null;
    final key = j['node_key'], rssi = j['rssi_dbm'], snr = j['snr_db'];
    if (at == null || key is! String || rssi is! num || snr is! num) {
      return null;
    }
    T? get<T>(String name) => j[name] is T ? j[name] as T : null;
    return CaptureObservation(
      at: at.toUtc(),
      nodeKey: key,
      nodeName: get<String>('node_name') ?? '',
      nodeType: get<String>('node_type') ?? '',
      pathLength: get<int>('path_length') ?? -1,
      pathHex: get<String>('path_hex') ?? '',
      nodeLatitude: get<num>('node_latitude')?.toDouble(),
      nodeLongitude: get<num>('node_longitude')?.toDouble(),
      recorderLatitude: get<num>('recorder_latitude')?.toDouble(),
      recorderLongitude: get<num>('recorder_longitude')?.toDouble(),
      positionSource: get<String>('position_source'),
      rssi: rssi.toInt(),
      snr: snr.toDouble(),
      noiseFloor: get<int>('noise_floor_dbm'),
      noiseAgeMs: get<int>('radio_snapshot_age_ms'),
      frequencyKhz: get<int>('frequency_khz'),
      bandwidthHz: get<int>('bandwidth_hz'),
      spreadingFactor: get<int>('spreading_factor'),
      codingRate: get<int>('coding_rate'),
      transport: get<String>('transport') ?? '',
    );
  }

  final DateTime at;

  /// The node's full public key, hex.
  final String nodeKey;
  final String nodeName;
  final String nodeType;

  /// Repeaters it came through, 0 for straight from the node, -1 when the
  /// packet doesn't say.
  final int pathLength;
  final String pathHex;
  final double? nodeLatitude;
  final double? nodeLongitude;

  /// Where the phone was, or the radio when the phone never said.
  final double? recorderLatitude;
  final double? recorderLongitude;

  /// Whose position that is: [capturePhone] or [captureRadio]. Null without
  /// a position, and in sessions from before this was noted.
  final String? positionSource;

  /// How well this very packet was heard.
  final int rssi;
  final double snr;

  /// The radio's latest noise floor reading, and how old it was.
  final int? noiseFloor;
  final int? noiseAgeMs;
  final int? frequencyKhz;
  final int? bandwidthHz;
  final int? spreadingFactor;
  final int? codingRate;

  /// How the radio is connected: bluetooth, usb or tcp.
  final String transport;

  LatLng? get recorder => recorderLatitude == null || recorderLongitude == null
      ? null
      : LatLng(recorderLatitude!, recorderLongitude!);

  LatLng? get node => nodeLatitude == null || nodeLongitude == null
      ? null
      : LatLng(nodeLatitude!, nodeLongitude!);

  /// Every column by name, in the order of the CSV file.
  Map<String, Object?> toJson() => {
    'timestamp': at.toUtc().toIso8601String(),
    'node_key': nodeKey,
    'node_name': nodeName,
    'node_type': nodeType,
    'path_length': pathLength,
    'path_hex': pathHex,
    'node_latitude': nodeLatitude,
    'node_longitude': nodeLongitude,
    'recorder_latitude': recorderLatitude,
    'recorder_longitude': recorderLongitude,
    'rssi_dbm': rssi,
    'snr_db': snr,
    'noise_floor_dbm': noiseFloor,
    'radio_snapshot_age_ms': noiseAgeMs,
    'frequency_khz': frequencyKhz,
    'bandwidth_hz': bandwidthHz,
    'spreading_factor': spreadingFactor,
    'coding_rate': codingRate,
    'transport': transport,
    'position_source': positionSource,
  };
}

/// The columns of the CSV file, in order.
const captureColumns = [
  'timestamp',
  'node_key',
  'node_name',
  'node_type',
  'path_length',
  'path_hex',
  'node_latitude',
  'node_longitude',
  'recorder_latitude',
  'recorder_longitude',
  'rssi_dbm',
  'snr_db',
  'noise_floor_dbm',
  'radio_snapshot_age_ms',
  'frequency_khz',
  'bandwidth_hz',
  'spreading_factor',
  'coding_rate',
  'transport',
  'position_source',
];

/// A session in the history, without its observations.
@immutable
final class CaptureSession {
  const CaptureSession({
    required this.id,
    required this.startedAt,
    this.endedAt,
    this.count = 0,
    this.nodes = 0,
    this.interrupted = false,
  });

  /// Reads a saved session, or gives null if [j] isn't one.
  static CaptureSession? fromJson(Object? j) => switch (j) {
    {'id': final String id, 'start': final int start} => CaptureSession(
      id: id,
      startedAt: DateTime.fromMillisecondsSinceEpoch(start, isUtc: true),
      endedAt: j['end'] is int
          ? DateTime.fromMillisecondsSinceEpoch(j['end'] as int, isUtc: true)
          : null,
      count: j['count'] is int ? j['count'] as int : 0,
      nodes: j['nodes'] is int ? j['nodes'] as int : 0,
      interrupted: j['cut'] == true,
    ),
    _ => null,
  };

  final String id;
  final DateTime startedAt;

  /// Null while it runs.
  final DateTime? endedAt;
  final int count;
  final int nodes;

  /// The app closed while it ran, so it ends at its last observation.
  final bool interrupted;

  Map<String, Object?> toJson() => {
    'id': id,
    'start': startedAt.millisecondsSinceEpoch,
    'end': ?endedAt?.millisecondsSinceEpoch,
    'count': count,
    'nodes': nodes,
    if (interrupted) 'cut': true,
  };
}

/// Reads the saved list of sessions, newest first.
List<CaptureSession> readCaptureIndex(String? raw) {
  if (raw == null) return const [];
  try {
    final json = jsonDecode(raw);
    if (json is! List) return const [];
    return [for (final j in json) ?CaptureSession.fromJson(j)]
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  } on FormatException {
    return const [];
  }
}

/// Reads one session's saved observations, oldest first.
List<CaptureObservation> readCaptureData(String? raw) {
  if (raw == null) return const [];
  try {
    final json = jsonDecode(raw);
    if (json is! List) return const [];
    return [for (final j in json) ?CaptureObservation.fromJson(j)];
  } on FormatException {
    return const [];
  }
}

// ---------------------------------------------------------------------------
// Files

/// What the signal columns mean, for whoever reads the file.
const captureSignalNote =
    'rssi_dbm and snr_db were measured on the packet itself. '
    'noise_floor_dbm is the latest reading the radio gave, '
    'radio_snapshot_age_ms before the packet. '
    'position_source says whether the recorder position came from the phone '
    'or is the one set in the radio.';

/// [session] as a JSON file.
String captureJson(
  CaptureSession session,
  List<CaptureObservation> observations,
) => const JsonEncoder.withIndent('  ').convert({
  'signal_note': captureSignalNote,
  'id': session.id,
  'started_at': session.startedAt.toUtc().toIso8601String(),
  'ended_at': session.endedAt?.toUtc().toIso8601String(),
  'observations': [for (final o in observations) o.toJson()],
});

/// [observations] as a CSV file. Text that a spreadsheet would run as a
/// formula gets an apostrophe in front, as a node can call itself anything.
String captureCsv(List<CaptureObservation> observations) {
  final out = StringBuffer('${captureColumns.join(',')}\r\n');
  for (final o in observations) {
    final row = o.toJson();
    out
      ..write([for (final c in captureColumns) _csvCell(row[c])].join(','))
      ..write('\r\n');
  }
  return out.toString();
}

String _csvCell(Object? value) {
  if (value == null) return '';
  if (value is! String) return '$value';
  // Spaces and control characters don't stop a formula from running.
  final safe = RegExp(r'^[\s\x00-\x1f]*[=+\-@\t\r＝＋－＠]').hasMatch(value)
      ? "'$value"
      : value;
  return RegExp('[",\r\n]').hasMatch(safe)
      ? '"${safe.replaceAll('"', '""')}"'
      : safe;
}

/// The name [session] is saved under, with its start in UTC.
String captureFileName(CaptureSession session, String extension) {
  final start = session.startedAt
      .toUtc()
      .toIso8601String()
      .substring(0, 19)
      .replaceAll(':', '-');
  return 'notoryx-coverage-$start.$extension';
}

// ---------------------------------------------------------------------------
// Comparing

/// One node heard in both sessions, with its best SNR in each.
typedef CapturePair = ({String key, String name, double a, double b});

/// What two sessions have in common and what not.
typedef CaptureComparison = ({
  int nodesA,
  int nodesB,
  List<CapturePair> both,
  List<({String key, String name})> onlyA,
  List<({String key, String name})> onlyB,

  /// Metres between the middles of the two sessions, when both have places.
  double? apart,
});

/// Compares what was heard in two sessions, by the nodes' keys.
CaptureComparison compareCaptures(
  List<CaptureObservation> a,
  List<CaptureObservation> b,
) {
  Map<String, ({String name, double snr})> best(List<CaptureObservation> list) {
    final out = <String, ({String name, double snr})>{};
    for (final o in list) {
      final old = out[o.nodeKey];
      out[o.nodeKey] = (
        name: o.nodeName.isEmpty ? old?.name ?? '' : o.nodeName,
        snr: old == null ? o.snr : math.max(old.snr, o.snr),
      );
    }
    return out;
  }

  final inA = best(a), inB = best(b);
  int byName(({String key, String name}) x, ({String key, String name}) y) =>
      x.name.toLowerCase().compareTo(y.name.toLowerCase());
  final both = <CapturePair>[
    for (final MapEntry(:key, :value) in inA.entries)
      if (inB[key] case final other?)
        (
          key: key,
          name: other.name.isEmpty ? value.name : other.name,
          a: value.snr,
          b: other.snr,
        ),
  ]..sort((x, y) => (y.b - y.a).abs().compareTo((x.b - x.a).abs()));
  final middleA = _middle(a), middleB = _middle(b);
  return (
    nodesA: inA.length,
    nodesB: inB.length,
    both: both,
    onlyA: [
      for (final MapEntry(:key, :value) in inA.entries)
        if (!inB.containsKey(key)) (key: key, name: value.name),
    ]..sort(byName),
    onlyB: [
      for (final MapEntry(:key, :value) in inB.entries)
        if (!inA.containsKey(key)) (key: key, name: value.name),
    ]..sort(byName),
    apart: middleA == null || middleB == null
        ? null
        : metresBetween(middleA, middleB),
  );
}

LatLng? _middle(List<CaptureObservation> list) {
  // Averaged as directions, so either side of the date line works too.
  var x = 0.0, y = 0.0, z = 0.0;
  for (final o in list) {
    final at = o.recorder;
    if (at == null) continue;
    final lat = at.latitudeInRad, lon = at.longitudeInRad;
    x += math.cos(lat) * math.cos(lon);
    y += math.cos(lat) * math.sin(lon);
    z += math.sin(lat);
  }
  if (x == 0 && y == 0 && z == 0) return null;
  return LatLng(
    math.atan2(z, math.sqrt(x * x + y * y)) * 180 / math.pi,
    math.atan2(y, x) * 180 / math.pi,
  );
}

// ---------------------------------------------------------------------------
// Recording

/// The session being recorded, or null when none is.
@immutable
final class CaptureRun {
  const CaptureRun({
    required this.id,
    required this.startedAt,
    this.observations = const [],
  });

  final String id;
  final DateTime startedAt;

  /// Oldest first.
  final List<CaptureObservation> observations;

  int get nodes => {for (final o in observations) o.nodeKey}.length;
}

/// What came of asking for a capture, or how the last one ended.
enum CaptureNotice {
  /// No radio is connected.
  noRadio,

  /// It was full, so it was ended and saved.
  full,

  /// Starting it pushed the oldest session out of the history.
  oldestRemoved,
}

final coverageCaptureProvider = NotifierProvider<CoverageCapture, CaptureRun?>(
  CoverageCapture.new,
);

/// Runs a capture. It lives apart from any screen, so changing tabs or
/// leaving the page doesn't end it.
class CoverageCapture extends Notifier<CaptureRun?> {
  StreamSubscription<RxLog>? _heard;
  StreamSubscription<CoverageFix>? _fixes;
  Timer? _saveSoon;
  Timer? _noiseTimer;
  Timer? _probe;
  bool _probing = false;

  /// The newest position the phone gave in this session.
  CoverageFix? _fix;
  ({int dbm, DateTime at})? _noise;

  /// Each node's newest advert, by its own clock, so that copies of one
  /// advert coming through several repeaters count once.
  final _newest = <String, int>{};

  late Future<void> _ready;

  /// Set when a session ended by itself, for the screen to say so.
  CaptureNotice? notice;

  MeshStore get _store => ref.read(storeProvider);
  DateTime _now() => ref.read(safetyClockProvider)().toUtc();

  @override
  CaptureRun? build() {
    final store = ref.read(storeProvider);
    ref.onDispose(() {
      final saving = _saveSoon?.isActive ?? false;
      _stopListening();
      if (saving) {
        if (_last case final run?) {
          unawaited(
            _write(store, run).then<void>((_) {}, onError: (Object _) {}),
          );
        }
      }
    });
    ref.listen(connectionProvider, (_, next) {
      if (state != null) _follow(next);
    });
    _ready = _closeInterrupted();
    return null;
  }

  /// The latest state, for saving while closing down.
  CaptureRun? _last;

  void _stopListening() {
    unawaited(_heard?.cancel());
    unawaited(_fixes?.cancel());
    _saveSoon?.cancel();
    _noiseTimer?.cancel();
    _probe?.cancel();
    _heard = null;
    _fixes = null;
    _noiseTimer = null;
    _probe = null;
  }

  /// Sessions the app closed on end at the last thing they heard.
  Future<void> _closeInterrupted() async {
    try {
      final raw = await _store.setting(captureIndexKey);
      final open = [
        for (final s in readCaptureIndex(raw))
          if (s.endedAt == null) s,
      ];
      for (final s in open) {
        final data = readCaptureData(
          await _store.setting('$captureDataPrefix${s.id}'),
        );
        await _putSession(
          _store,
          CaptureSession(
            id: s.id,
            startedAt: s.startedAt,
            endedAt: data.lastOrNull?.at ?? s.startedAt,
            count: data.length,
            nodes: {for (final o in data) o.nodeKey}.length,
            interrupted: true,
          ),
        );
      }
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('capture: $e');
    }
  }

  /// Starts a session. Gives something to tell the person, if there is.
  Future<CaptureNotice?> start() async {
    await _ready;
    if (state != null || !ref.mounted) return null;
    if (ref.read(connectionProvider) is! Connected) {
      return CaptureNotice.noRadio;
    }
    // Asked for, but not needed: without it the radio's own position stands
    // in.
    final located = await ref.read(coverageLocationAllowedProvider)();
    if (!ref.mounted || state != null) return null;
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return CaptureNotice.noRadio;
    final now = _now();
    _newest.clear();
    _fix = null;
    _noise = null;
    notice = null;
    final run = CaptureRun(id: '${now.millisecondsSinceEpoch}', startedAt: now);
    state = _last = run;
    if (located) _followFixes();
    _follow(connection);
    final removed = await _write(_store, run);
    return removed ? CaptureNotice.oldestRemoved : null;
  }

  /// Ends the session and keeps it in the history.
  Future<void> stop() async {
    final run = state;
    if (run == null) return;
    _stopListening();
    state = _last = null;
    await _write(_store, run, ended: _now());
  }

  /// Asks GPS for a position when none came for a while, as standing still
  /// can mean that no new ones arrive by themselves.
  Future<void> _probeGps() async {
    final run = state;
    if (_probing || run == null) return;
    final f = _fix;
    if (f != null && _now().difference(f.time.toUtc()) < coverageProbeEvery) {
      return;
    }
    _probing = true;
    try {
      final fix = await ref.read(coverageFixNowProvider)();
      if (fix != null && ref.mounted && state?.id == run.id) _fix = fix;
    } finally {
      _probing = false;
    }
  }

  void _followFixes() {
    _probe = Timer.periodic(coverageProbeEvery, (_) => unawaited(_probeGps()));
    try {
      _fixes = ref
          .read(coverageFixesProvider)()
          .listen(
            (f) => _fix = f,
            onError: (Object e) {
              if (!ref.mounted) return;
              ref.read(connectionLogProvider).add('capture GPS: $e');
            },
          );
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('capture GPS: $e');
    }
  }

  void _follow(RadioConnectionState connection) {
    unawaited(_heard?.cancel());
    _heard = null;
    _noiseTimer?.cancel();
    _noiseTimer = null;
    if (connection is! Connected) return;
    _heard = connection.sync.heard.listen((rx) => _onHeard(connection, rx));
    unawaited(_readNoise(connection));
    _noiseTimer = Timer.periodic(
      captureNoiseEvery,
      (_) => unawaited(_readNoise(connection)),
    );
  }

  Future<void> _readNoise(Connected connection) async {
    try {
      final stats = await connection.sync.session.request<RadioStats>(
        const GetRadioStats(),
      );
      if (ref.mounted) _noise = (dbm: stats.noiseFloor, at: _now());
    } on Object {
      // Older firmware has none; the column stays empty.
      _noiseTimer?.cancel();
    }
  }

  void _onHeard(Connected connection, RxLog rx) {
    final run = state;
    if (run == null) return;
    final heard = advertIn(rx);
    if (heard == null || heard.advert.publicKey == connection.radio.key) return;
    final (:header, :advert) = heard;
    if (_newest[advert.publicKey] == advert.timestamp) return;
    _newest[advert.publicKey] = advert.timestamp;

    final now = _now();
    final self = switch (ref.read(connectionProvider)) {
      Connected(:final radio) => radio.self,
      _ => connection.radio.self,
    };
    final flood =
        header.route == RouteKind.flood ||
        header.route == RouteKind.transportFlood;
    // On a packet sent along a route, the path is what is still to come.
    final known = flood || header.path.isEmpty;
    final fix = _fix;
    final phone =
        fix != null &&
            fix.accuracy <= coverageMaxAccuracy &&
            now.difference(fix.time.toUtc()) <= captureFixMaxAge
        ? LatLng(fix.latitude, fix.longitude)
        : null;
    final lat = self.latitude, lon = self.longitude;
    final radio = lat == null || lon == null || (lat == 0 && lon == 0)
        ? null
        : LatLng(lat, lon);
    // The position set in the radio can be anywhere, so it only stands in
    // when the phone never gave one.
    final recorder = phone ?? (fix == null ? radio : null);
    final node = _place(advert.latitude, advert.longitude);
    final noise = _noise;
    final run2 = CaptureRun(
      id: run.id,
      startedAt: run.startedAt,
      observations: [
        ...run.observations,
        CaptureObservation(
          at: now,
          nodeKey: advert.publicKey,
          nodeName: advert.name ?? '',
          nodeType: NodeType.values
              .firstWhere(
                (t) => t.value == advert.type,
                orElse: () => NodeType.unknown,
              )
              .name,
          pathLength: known ? header.hopCount : -1,
          pathHex: known ? toHex(header.path) : '',
          nodeLatitude: node?.latitude,
          nodeLongitude: node?.longitude,
          recorderLatitude: recorder?.latitude,
          recorderLongitude: recorder?.longitude,
          positionSource: recorder == null
              ? null
              : phone == null
              ? captureRadio
              : capturePhone,
          rssi: rx.rssi,
          snr: rx.snr,
          noiseFloor: noise?.dbm,
          noiseAgeMs: noise == null
              ? null
              : now.difference(noise.at).inMilliseconds,
          frequencyKhz: (self.frequencyMhz * 1000).round(),
          bandwidthHz: (self.bandwidthKhz * 1000).round(),
          spreadingFactor: self.spreadingFactor,
          codingRate: self.codingRate,
          transport: switch (connection.target) {
            BleTarget() => 'bluetooth',
            UsbTarget() => 'usb',
            TcpTarget() => 'tcp',
            DemoTarget() => 'demo',
          },
        ),
      ],
    );
    state = _last = run2;
    if (run2.observations.length >= captureObservationsMax) {
      notice = CaptureNotice.full;
      unawaited(stop());
      return;
    }
    if (_saveSoon?.isActive ?? false) return;
    final store = _store;
    _saveSoon = Timer(captureSaveDelay, () {
      final now = _last;
      if (now == null) return;
      unawaited(
        _write(store, now).then<void>(
          (_) {},
          onError: (Object e) {
            if (ref.mounted) ref.read(connectionLogProvider).add('capture: $e');
          },
        ),
      );
    });
  }

  static LatLng? _place(double? lat, double? lon) =>
      lat == null ||
          lon == null ||
          (lat == 0 && lon == 0) ||
          lat.abs() > 90 ||
          lon.abs() > 180
      ? null
      : LatLng(lat, lon);

  /// One save at a time, so a late one can't undo the last.
  Future<void> _saves = Future.value();

  /// Saves [run]. Whether an old session made room for it.
  Future<bool> _write(MeshStore store, CaptureRun run, {DateTime? ended}) {
    final done = _saves.then((_) async {
      await store.saveSetting(
        '$captureDataPrefix${run.id}',
        jsonEncode([for (final o in run.observations) o.toJson()]),
      );
      return _putSession(
        store,
        CaptureSession(
          id: run.id,
          startedAt: run.startedAt,
          endedAt: ended,
          count: run.observations.length,
          nodes: run.nodes,
        ),
      );
    });
    _saves = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }
}

/// Puts [session] in the list, dropping the oldest ones past
/// [captureSessionsMax]. Whether any was dropped.
Future<bool> _putSession(MeshStore store, CaptureSession session) async {
  final dropped = <String>[];
  await store.changeSetting(captureIndexKey, (raw) {
    final all = [
      session,
      for (final s in readCaptureIndex(raw))
        if (s.id != session.id) s,
    ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    dropped
      ..clear()
      ..addAll([for (final s in all.skip(captureSessionsMax)) s.id]);
    return jsonEncode([
      for (final s in all.take(captureSessionsMax)) s.toJson(),
    ]);
  });
  for (final id in dropped) {
    await store.removeSetting('$captureDataPrefix$id');
  }
  return dropped.isNotEmpty;
}

/// Deletes one session from the history.
Future<void> deleteCapture(MeshStore store, String id) async {
  await store.changeSetting(
    captureIndexKey,
    (raw) => jsonEncode([
      for (final s in readCaptureIndex(raw))
        if (s.id != id) s.toJson(),
    ]),
  );
  await store.removeSetting('$captureDataPrefix$id');
}

/// The sessions kept, newest first. Empty under the cover.
final captureHistoryProvider = StreamProvider<List<CaptureSession>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(captureIndexKey)
        .map((rows) => readCaptureIndex(rows[''])),
  ),
);

/// One session's observations, oldest first. Empty under the cover.
final captureDataProvider = FutureProvider.autoDispose
    .family<List<CaptureObservation>, String>((ref, id) async {
      if (ref.watch(coverModeProvider)) return const [];
      return readCaptureData(
        await ref.watch(storeProvider).setting('$captureDataPrefix$id'),
      );
    });

/// What the running capture heard, for screens. Empty under the cover.
final captureLiveProvider = Provider<List<CaptureObservation>>(
  (ref) => ref.watch(coverModeProvider)
      ? const []
      : ref.watch(coverageCaptureProvider)?.observations ?? const [],
);
