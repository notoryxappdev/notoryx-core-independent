/// The history that the person's own NOTORYX Ops station kept of their
/// repeaters, fetched when asked for. It only ever reads: nothing about the
/// repeaters, and no password, is sent to the station.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../data/data.dart';
import 'capped_fetch.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'fleet.dart';
import 'rule_web.dart' show isLocalHost;
import 'safety.dart' show safetyClockProvider;

/// The port a station listens on unless the address says otherwise.
const stationPort = 8484;

/// How many days of history are asked for.
const stationDays = 7;

/// The time each request gets, answer included.
const stationTimeout = Duration(seconds: 10);

/// The most a station may answer with: to the list, and for one repeater.
const stationListMaxBytes = 1024 * 1024;
const stationHistoryMaxBytes = 4 * 1024 * 1024;

/// The most repeaters read from a station's list.
const _maxListed = 1000;

const _addressSetting = 'fleet_station';

/// The station [text] stands for: a name or number, with a port or without,
/// or a web address. Null when it isn't one.
///
/// Without a port it is [stationPort], except for a https address, which
/// has its own. A name and password in it aren't allowed.
Uri? parseStation(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.length > 300 || trimmed.contains(' ')) {
    return null;
  }
  final withScheme = trimmed.contains('://') ? trimmed : 'http://$trimmed';
  final uri = Uri.tryParse(withScheme);
  if (uri == null ||
      !(uri.isScheme('http') || uri.isScheme('https')) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  // `:80` is dropped by the address itself, so it is looked for in the text.
  final named = RegExp(r':\d+(/|$)').hasMatch(
    withScheme.substring(withScheme.indexOf('://') + 3).split(']').last,
  );
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.isScheme('http') && !named ? stationPort : uri.port,
    path: path,
  );
}

/// Whether what goes to [station] could be read on the way: it isn't
/// encrypted and leaves the phone's own network.
bool stationInTheOpen(Uri station) =>
    station.isScheme('http') &&
    !isLocalHost(station.host) &&
    // A name without a dot is one only the own network knows.
    (station.host.contains('.') || station.host.contains(':'));

Uri _page(Uri station, List<String> parts, [Map<String, String>? query]) =>
    station.replace(
      pathSegments: [...station.pathSegments, ...parts],
      queryParameters: query,
    );

/// Why a station's history didn't come.
enum StationProblem implements Exception {
  /// It can't be reached, or took too long.
  noAnswer,

  /// It wants someone to sign in, which this app doesn't do.
  signIn,

  /// What came back isn't from a station.
  notStation,

  /// More came back than is safe to read.
  tooBig,

  /// The person stopped it.
  stopped,
}

/// A repeater a station looks after.
typedef StationRepeater = ({String id, String key, String name});

/// One reading a station took. Values it didn't have are null.
typedef StationReading = ({
  DateTime at,
  int? batteryMv,
  int? noiseFloor,
  int? rssi,
  double? snr,
  int? upSeconds,
  int? neighbours,
});

/// What a station answered for one repeater.
typedef StationHistory = ({List<StationReading> readings, String? firmware});

/// What is kept from a station for one repeater, oldest first.
final class StationRecord {
  const StationRecord({this.readings = const [], this.firmware, this.station});

  final List<StationReading> readings;

  /// The newest firmware it reported.
  final String? firmware;

  /// Where the last readings came from, as its address is written.
  final String? station;

  static StationRecord _read(String? raw) {
    if (raw == null) return const StationRecord();
    try {
      if (jsonDecode(raw) case {'r': final List rows} && final Map json) {
        return StationRecord(
          firmware: json['f'] is String ? json['f'] as String : null,
          station: json['h'] is String ? json['h'] as String : null,
          readings: [
            for (final row in rows)
              if (row case [
                final int at,
                final int? mv,
                final int? noise,
                final int? rssi,
                final num? snr,
                final int? up,
                final int? neighbours,
              ])
                (
                  at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
                  batteryMv: mv,
                  noiseFloor: noise,
                  rssi: rssi,
                  snr: snr?.toDouble(),
                  upSeconds: up,
                  neighbours: neighbours,
                ),
          ],
        );
      }
    } on FormatException {
      // Unreadable: it can be fetched again.
    }
    return const StationRecord();
  }

  String _write() => jsonEncode({
    'f': ?firmware,
    'h': ?station,
    'r': [
      for (final r in readings)
        [
          r.at.millisecondsSinceEpoch ~/ 1000,
          r.batteryMv,
          r.noiseFloor,
          r.rssi,
          r.snr,
          r.upSeconds,
          r.neighbours,
        ],
    ],
  });
}

int? _whole(Object? v, int min, int max) =>
    v is num && v.isFinite && v >= min && v <= max ? v.round() : null;

List<Object?>? _rowsOf(Object? json) => switch (json) {
  final List<Object?> list => list,
  // A list with something around it.
  final Map<String, Object?> map =>
    map.values.whereType<List<Object?>>().firstOrNull,
  _ => null,
};

/// The repeaters in a station's answer to `/api/fleet`, those with a usable
/// key. Null when it isn't such an answer.
List<StationRepeater>? readStationFleet(Object? json) {
  final rows = _rowsOf(json);
  if (rows == null) return null;
  final seen = <String>{};
  final out = <StationRepeater>[];
  for (final row in rows) {
    if (row is! Map || out.length >= _maxListed) continue;
    final id = row['id'];
    final key = row['public_key'];
    if ((id is! int && id is! String) || '$id'.isEmpty || key is! String) {
      continue;
    }
    final parsed = parseFleetKey(key);
    if (parsed == null || !seen.add(parsed)) continue;
    final name = row['name'];
    final short = name is String
        ? name.replaceAll(RegExp(r'[\x00-\x1f]'), ' ').trim()
        : '';
    out.add((
      id: '$id',
      key: parsed,
      name: String.fromCharCodes(short.runes.take(40)),
    ));
  }
  return rows.isNotEmpty && out.isEmpty ? null : out;
}

/// The readings in a station's answer for one repeater, oldest first.
/// Times it can't have been asked at, by [now], and polls that failed are
/// left out. Null when it isn't such an answer.
StationHistory? readStationHistory(Object? json, DateTime now) {
  final rows = _rowsOf(json);
  if (rows == null) return null;
  final byTime = <int, StationReading>{};
  String? firmware;
  var firmwareAt = 0;
  for (final row in rows) {
    if (row is! Map) continue;
    final at = _whole(
      row['polled_at'],
      DateTime.utc(2020).millisecondsSinceEpoch ~/ 1000,
      now.add(const Duration(minutes: 10)).millisecondsSinceEpoch ~/ 1000,
    );
    final ok = row['ok'];
    if (at == null || !(ok == true || ok == 1)) continue;
    final snr = row['last_snr'];
    final neighbours = row['neighbours'];
    final reading = (
      at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
      // 0 is what a repeater without a battery says.
      batteryMv: _whole(row['battery_mv'], 1, 100000),
      noiseFloor: _whole(row['noise_floor'], -200, -1),
      rssi: _whole(row['last_rssi'], -200, 50),
      snr: snr is num && snr.isFinite && snr.abs() <= 100
          ? snr.toDouble()
          : null,
      upSeconds: _whole(row['uptime_s'], 0, 0xFFFFFFFF),
      neighbours: neighbours is List
          ? neighbours.length
          : _whole(neighbours, 0, 100000),
    );
    byTime[at] = reading;
    final version = row['firmware'];
    if (version is String && version.trim().isNotEmpty && at >= firmwareAt) {
      firmwareAt = at;
      firmware = String.fromCharCodes(version.trim().runes.take(80));
    }
  }
  return (
    readings: byTime.values.toList()..sort((a, b) => a.at.compareTo(b.at)),
    firmware: firmware,
  );
}

/// Makes the client for a request. Tests and the demo replace it.
final stationClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// A page to sign in on, by its address and by what is on it.
final _login = RegExp('log-?in|sign-?in|auth|sso', caseSensitive: false);
final _passwordField = RegExp(
  '<input[^>]{0,300}type=["\']?password',
  caseSensitive: false,
);

/// Whether [body] is a page with a password to fill in. Only its start is
/// looked at, so that a huge odd answer can't keep the phone busy.
bool _asksPassword(String body) => _passwordField.hasMatch(
  body.length > 64 * 1024 ? body.substring(0, 64 * 1024) : body,
);

/// Asks a station, one page at a time.
final class StationReader {
  const StationReader(this._client, this.station, this._cancel);

  final http.Client _client;
  final Uri station;
  final CancelSwitch _cancel;

  Future<Object?> _get(Uri page, int maxBytes) async {
    // Nothing goes along but the address itself, and a page that sends the
    // app elsewhere isn't followed.
    final request = http.Request('GET', page)
      ..followRedirects = false
      ..headers['accept'] = 'application/json';
    final Fetched answer;
    try {
      answer = await fetchCapped(
        _client,
        request,
        maxBytes: maxBytes,
        timeout: stationTimeout,
        cancel: _cancel,
      );
    } on FetchException catch (e) {
      throw switch (e.problem) {
        FetchProblem.cancelled => StationProblem.stopped,
        FetchProblem.tooBig => StationProblem.tooBig,
        _ => StationProblem.noAnswer,
      };
    }
    final status = answer.status;
    final body = utf8.decode(answer.bytes, allowMalformed: true);
    final moved = status >= 300 && status < 400;
    if (status == 401 ||
        status == 403 ||
        (moved && _login.hasMatch(answer.headers['location'] ?? ''))) {
      throw StationProblem.signIn;
    }
    final Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      throw _asksPassword(body)
          ? StationProblem.signIn
          : StationProblem.notStation;
    }
    if (status != 200) throw StationProblem.notStation;
    return json;
  }

  Future<List<StationRepeater>> fleet() async =>
      readStationFleet(
        await _get(_page(station, const ['api', 'fleet']), stationListMaxBytes),
      ) ??
      (throw StationProblem.notStation);

  Future<StationHistory> history(String id, DateTime now) async =>
      readStationHistory(
        await _get(
          _page(
            station,
            ['api', 'fleet', id, 'history'],
            {'days': '$stationDays'},
          ),
          stationHistoryMaxBytes,
        ),
        now,
      ) ??
      (throw StationProblem.notStation);
}

/// Keeps what came from a station in the settings table, apart from what
/// this phone's radio heard itself, so that it can always be told apart.
final class StationStore {
  const StationStore(this._store);

  final MeshStore _store;

  /// The address as it was last used, or nothing.
  Future<String> address() async => await _store.setting(_addressSetting) ?? '';

  Future<void> saveAddress(String text) => text.isEmpty
      ? _store.removeSetting(_addressSetting)
      : _store.saveSetting(_addressSetting, text);

  Stream<StationRecord> watch(String key) => _store
      .watchSettingsWithPrefix('$fleetStationPrefix$key')
      .map((s) => StationRecord._read(s['']));

  /// Adds [history] to what is kept for [key] and returns how many readings
  /// were new. Does nothing for a repeater that isn't on the list.
  Future<int> add(
    String key,
    StationHistory history, {
    required String station,
    required DateTime now,
  }) async {
    final fleet = await FleetStore(_store).load();
    if (!fleet.any((r) => r.key == key)) return 0;
    var added = 0;
    await _store.changeSetting('$fleetStationPrefix$key', (raw) {
      final before = StationRecord._read(raw);
      final cutoff = now.subtract(fleetHistoryKeep);
      final known = {for (final r in before.readings) r.at};
      final fresh = [
        for (final r in history.readings)
          if (!r.at.isBefore(cutoff) && !known.contains(r.at)) r,
      ];
      added = fresh.length;
      final all = [
        for (final r in before.readings)
          if (!r.at.isBefore(cutoff)) r,
        ...fresh,
      ]..sort((a, b) => a.at.compareTo(b.at));
      final cap = fleetHistoryCap(fleet.length);
      if (all.isEmpty) return null;
      return StationRecord(
        readings: all.length > cap ? all.sublist(all.length - cap) : all,
        firmware: history.firmware ?? before.firmware,
        station: station,
      )._write();
    });
    // One taken off the list meanwhile leaves nothing behind.
    if (!(await FleetStore(_store).load()).any((r) => r.key == key)) {
      await _store.removeSetting('$fleetStationPrefix$key');
    }
    return added;
  }
}

final stationStoreProvider = Provider<StationStore>(
  (ref) => StationStore(ref.watch(storeProvider)),
);

/// What a station told about one repeater, by its key.
final stationRecordProvider = StreamProvider.autoDispose
    .family<StationRecord, String>(
      (ref, key) => ref.watch(coverModeProvider)
          ? Stream.value(const StationRecord())
          : ref.watch(stationStoreProvider).watch(key),
    );

/// How fetching goes, and what came of it.
final class StationFetchState {
  const StationFetchState({
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.problem,
    this.added = const {},
    this.failed = const {},
    this.others = const [],
    this.finished = false,
  });

  final bool running;
  final int done;
  final int total;

  /// Why it ended early.
  final StationProblem? problem;

  /// How many new readings each repeater got, by its key.
  final Map<String, int> added;

  /// Those on the list whose history couldn't be read.
  final Set<String> failed;

  /// Repeaters the station knows that aren't on the list here.
  final List<StationRepeater> others;
  final bool finished;
}

final stationFetchProvider =
    NotifierProvider.autoDispose<StationFetch, StationFetchState>(
      StationFetch.new,
    );

/// Fetches the history of every repeater on the list that the station
/// knows, when the person asks and never by itself.
class StationFetch extends Notifier<StationFetchState> {
  CancelSwitch? _cancel;

  @override
  StationFetchState build() {
    // Raising the cover stops it and clears what it showed.
    ref.watch(coverModeProvider);
    ref.onDispose(() {
      stop();
      _cancel = null;
    });
    return const StationFetchState();
  }

  void stop() => _cancel?.cancel();

  Future<void> fetch(Uri station) async {
    if (state.running || ref.read(coverModeProvider)) return;
    final cancel = _cancel = CancelSwitch();
    final store = ref.read(stationStoreProvider);
    final fleetStore = ref.read(fleetStoreProvider);
    final clock = ref.read(safetyClockProvider);
    final client = ref.read(stationClientProvider)();
    bool current() => ref.mounted && identical(_cancel, cancel);
    final added = <String, int>{};
    final failed = <String>{};
    var others = const <StationRepeater>[];
    StationProblem? problem;
    var done = 0, total = 0;
    void show({bool running = true}) {
      if (!current()) return;
      state = StationFetchState(
        running: running,
        done: done,
        total: total,
        problem: problem,
        added: {...added},
        failed: {...failed},
        others: others,
        finished: !running,
      );
    }

    show();
    try {
      final reader = StationReader(client, station, cancel);
      final listed = await reader.fleet();
      final mine = {for (final r in await fleetStore.load()) r.key};
      final known = [
        for (final r in listed)
          if (mine.contains(r.key)) r,
      ];
      others = [
        for (final r in listed)
          if (!mine.contains(r.key)) r,
      ];
      total = known.length;
      show();
      for (final r in known) {
        try {
          final now = clock();
          added[r.key] = await store.add(
            r.key,
            await reader.history(r.id, now),
            station: station.authority,
            now: now,
          );
        } on StationProblem catch (e) {
          // Without the station or the person there is no point going on.
          if (e != StationProblem.notStation && e != StationProblem.tooBig) {
            rethrow;
          }
          failed.add(r.key);
        }
        done++;
        show();
      }
    } on StationProblem catch (e) {
      problem = e;
    } finally {
      client.close();
      show(running: false);
    }
  }

  /// Puts one of the [StationFetchState.others] on the list. Throws a
  /// [FleetAddProblem] when that can't be.
  Future<void> addToFleet(StationRepeater repeater) async {
    await ref.read(fleetStoreProvider).add(repeater.key, name: repeater.name);
    if (!ref.mounted) return;
    final now = state;
    state = StationFetchState(
      running: now.running,
      done: now.done,
      total: now.total,
      problem: now.problem,
      added: now.added,
      failed: now.failed,
      finished: now.finished,
      others: [
        for (final r in now.others)
          if (r.key != repeater.key) r,
      ],
    );
  }
}
