/// The person's own repeaters, looked after from one page: the list, what
/// each one last reported, and a short history for charts. Everything stays
/// on this phone and isn't tied to one radio.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'text_folding.dart';

/// How many repeaters the list holds.
const fleetMax = 64;

/// How long, and how many polls, a repeater's history reaches back.
const fleetHistoryKeep = Duration(days: 90);
const fleetHistoryMax = 2000;

/// Polls kept across the whole list, so a full list can't fill the phone.
/// Shared out evenly once the list grows past 24 repeaters.
const fleetHistoryTotal = 48000;

/// A repeater that hasn't answered for this long counts as quiet.
const fleetQuietAfter = Duration(hours: 3);

/// A battery under this, per cell, counts as low.
const fleetLowCellVolts = 3.6;

/// Why a poll didn't work.
enum FleetFailure { notInContacts, loginRefused, noAnswer, other }

/// How a repeater is doing, the first that applies.
enum FleetStatus { notPolled, quiet, lowBattery, firmwareBehind, healthy }

/// What a repeater last told us.
final class FleetHealth {
  const FleetHealth({
    this.polledAt,
    this.answeredAt,
    this.batteryMv,
    this.noiseFloor,
    this.snr,
    this.upSeconds,
    this.firmware,
    this.firmwareAt,
    this.neighbours,
    this.neighboursAt,
    this.failure,
  });

  /// When it was last asked, answered or not.
  final DateTime? polledAt;

  /// When it last answered with its status.
  final DateTime? answeredAt;
  final int? batteryMv;

  /// dBm.
  final int? noiseFloor;

  /// How well it heard the last packet, in dB.
  final double? snr;
  final int? upSeconds;

  /// Its answer to `ver`, and when that was read.
  final String? firmware;
  final DateTime? firmwareAt;

  /// How many nodes it hears directly, and when that was read.
  final int? neighbours;
  final DateTime? neighboursAt;

  /// Why the last poll failed; null after one that worked.
  final FleetFailure? failure;

  /// Battery in volts, or null when it never reported one.
  double? get batteryVolts => switch (batteryMv) {
    null || 0 => null,
    final mv => mv / 1000,
  };

  Map<String, Object?> _json() => {
    'p': ?_seconds(polledAt),
    'a': ?_seconds(answeredAt),
    'b': ?batteryMv,
    'nf': ?noiseFloor,
    's': ?snr,
    'u': ?upSeconds,
    'f': ?firmware,
    'fa': ?_seconds(firmwareAt),
    'nb': ?neighbours,
    'na': ?_seconds(neighboursAt),
    'e': ?failure?.name,
  };

  static FleetHealth _read(Map<Object?, Object?> j) => FleetHealth(
    polledAt: _time(j['p']),
    answeredAt: _time(j['a']),
    batteryMv: _int(j['b']),
    noiseFloor: _int(j['nf']),
    snr: switch (j['s']) {
      final num n => n.toDouble(),
      _ => null,
    },
    upSeconds: _int(j['u']),
    firmware: switch (j['f']) {
      final String s => s,
      _ => null,
    },
    firmwareAt: _time(j['fa']),
    neighbours: _int(j['nb']),
    neighboursAt: _time(j['na']),
    failure: FleetFailure.values.asNameMap()[j['e']],
  );
}

int? _seconds(DateTime? t) =>
    t == null ? null : t.millisecondsSinceEpoch ~/ 1000;
int? _int(Object? v) => v is num ? v.toInt() : null;
DateTime? _time(Object? v) =>
    v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000) : null;

/// One repeater on the list.
final class FleetRepeater {
  const FleetRepeater({
    required this.key,
    required this.name,
    this.health = const FleetHealth(),
  });

  /// Its public key: 64 lowercase hex characters.
  final String key;

  /// The name given when it was added; may be empty.
  final String name;
  final FleetHealth health;

  /// The name to show: the given one, or the start of the key.
  String get label => name.isEmpty ? key.substring(0, 12).toUpperCase() : name;

  FleetRepeater withHealth(FleetHealth health) =>
      FleetRepeater(key: key, name: name, health: health);
}

/// One poll that was answered, reduced to what the charts show.
typedef FleetPoint = ({DateTime at, int batteryMv, int noiseFloor});

/// Why a repeater can't be added.
enum FleetAddProblem implements Exception { badKey, listed, full }

/// [input] as a public key in lowercase hex, or null when it isn't one.
/// Spaces, colons and dashes between the characters are fine.
String? parseFleetKey(String input) {
  final hex = input.replaceAll(RegExp(r'[\s:\-]'), '').toLowerCase();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) ? hex : null;
}

/// How many cells a battery reading of [volts] most likely comes from: one
/// lithium cell tops out near 4.2 V.
int fleetCells(double volts) => (volts / 4.4).ceil().clamp(1, 4);

/// Whether a battery at [volts] is under [fleetLowCellVolts] per cell.
bool fleetBatteryLow(double volts) =>
    volts / fleetCells(volts) < fleetLowCellVolts;

final _versionNumber = RegExp(r'\d+(?:\.\d+)+');

/// The numbers of the version in [firmware], such as `[1, 18, 0]`; null
/// when it has none.
List<int>? firmwareNumbers(String? firmware) {
  final found = _versionNumber.firstMatch(firmware ?? '')?[0];
  if (found == null) return null;
  final numbers = <int>[];
  for (final part in found.split('.')) {
    // A repeater can send anything, also more digits than a number holds.
    final number = int.tryParse(part);
    if (number == null) return null;
    numbers.add(number);
  }
  return numbers;
}

/// Below zero when version [a] is older than [b], above when newer.
int compareFirmware(List<int> a, List<int> b) {
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// The newest version any of [repeaters] reported, or null when none did.
List<int>? newestFirmware(Iterable<FleetRepeater> repeaters) {
  List<int>? newest;
  for (final r in repeaters) {
    final v = firmwareNumbers(r.health.firmware);
    if (v != null && (newest == null || compareFirmware(v, newest) > 0)) {
      newest = v;
    }
  }
  return newest;
}

/// How far ahead of the clock an answer may be before it counts as one
/// noted while the clock was wrong.
const _aheadOk = Duration(minutes: 10);

/// How a repeater with [health] is doing at [now], given the [newest]
/// firmware on the list.
FleetStatus fleetStatus(FleetHealth health, DateTime now, {List<int>? newest}) {
  if (health.polledAt == null) return FleetStatus.notPolled;
  final answered = health.answeredAt;
  if (answered == null ||
      answered.difference(now) > _aheadOk ||
      now.difference(answered) > fleetQuietAfter) {
    return FleetStatus.quiet;
  }
  final volts = health.batteryVolts;
  if (volts != null && fleetBatteryLow(volts)) return FleetStatus.lowBattery;
  final version = firmwareNumbers(health.firmware);
  if (version != null &&
      newest != null &&
      compareFirmware(version, newest) < 0) {
    return FleetStatus.firmwareBehind;
  }
  return FleetStatus.healthy;
}

/// Ways to order the list.
enum FleetSort { status, name, battery, lastHeard }

/// What needs looking at first when sorting by status.
const _urgency = [
  FleetStatus.quiet,
  FleetStatus.lowBattery,
  FleetStatus.firmwareBehind,
  FleetStatus.notPolled,
  FleetStatus.healthy,
];

/// [repeaters] in the order [sort] asks for, names breaking ties. By
/// status puts trouble first, by battery the lowest first, and by last
/// heard the most recent first; unknown values go last. [lastHeard] says
/// when each was last heard, if ever.
List<FleetRepeater> sortFleet(
  List<FleetRepeater> repeaters,
  FleetSort sort,
  DateTime now, {
  DateTime? Function(FleetRepeater repeater)? lastHeard,
}) {
  final newest = newestFirmware(repeaters);
  int byName(FleetRepeater a, FleetRepeater b) {
    final names = foldText(a.label).compareTo(foldText(b.label));
    return names != 0 ? names : a.key.compareTo(b.key);
  }

  int rank(FleetRepeater r) =>
      _urgency.indexOf(fleetStatus(r.health, now, newest: newest));
  num volts(FleetRepeater r) => r.health.batteryVolts ?? double.infinity;
  int heard(FleetRepeater r) =>
      -((lastHeard ?? (r) => r.health.answeredAt)(r)?.millisecondsSinceEpoch ??
          0);
  int by(FleetRepeater a, FleetRepeater b) => switch (sort) {
    FleetSort.status => rank(a).compareTo(rank(b)),
    FleetSort.name => 0,
    FleetSort.battery => volts(a).compareTo(volts(b)),
    FleetSort.lastHeard => heard(a).compareTo(heard(b)),
  };
  return [...repeaters]..sort((a, b) {
    final first = by(a, b);
    return first != 0 ? first : byName(a, b);
  });
}

/// How many polls one repeater's history keeps on a list of [count].
int fleetHistoryCap(int count) => count <= 0
    ? fleetHistoryMax
    : (fleetHistoryTotal ~/ count).clamp(1, fleetHistoryMax);

const _listSetting = 'fleet_v1:list';
String _historySetting(String key) => 'fleet_v1:h:$key';

/// Setting key prefix for what a station told about a repeater, see
/// fleet_station.dart.
const fleetStationPrefix = 'fleet_v1:s:';

List<FleetRepeater> _decodeList(String? raw) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  return [
    if (stored is List)
      for (final e in stored)
        if (e case {'k': final String key, 'n': final String name}
            when parseFleetKey(key) == key)
          FleetRepeater(key: key, name: name, health: FleetHealth._read(e)),
  ].take(fleetMax).toList();
}

String _encodeList(List<FleetRepeater> list) => jsonEncode([
  for (final r in list) {'k': r.key, 'n': r.name, ...r.health._json()},
]);

List<FleetPoint> _decodeHistory(String? raw) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  return [
    if (stored is List)
      for (final e in stored)
        if (e case [final int at, final int mv, final int noise])
          (
            at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
            batteryMv: mv,
            noiseFloor: noise,
          ),
  ];
}

/// Reads and changes the list and its history in the settings table.
class FleetStore {
  FleetStore(this._store);

  final MeshStore _store;

  /// The list as stored, in the order added.
  Future<List<FleetRepeater>> load() async =>
      _decodeList(await _store.setting(_listSetting));

  /// The list, again whenever it changes.
  Stream<List<FleetRepeater>> watch() => _store
      .watchSettingsWithPrefix(_listSetting)
      .map((settings) => _decodeList(settings['']));

  /// Adds the repeater with [keyInput] and returns its key. Throws a
  /// [FleetAddProblem] when the key is wrong, already listed, or the list
  /// is full.
  Future<String> add(String keyInput, {String name = ''}) async {
    final key = parseFleetKey(keyInput);
    if (key == null) throw FleetAddProblem.badKey;
    await _store.changeSetting(_listSetting, (raw) {
      final list = _decodeList(raw);
      if (list.any((r) => r.key == key)) throw FleetAddProblem.listed;
      if (list.length >= fleetMax) throw FleetAddProblem.full;
      final short = name.trim();
      return _encodeList([
        ...list,
        FleetRepeater(
          key: key,
          name: short.length > 40 ? short.substring(0, 40) : short,
        ),
      ]);
    });
    return key;
  }

  /// Takes [key] off the list and deletes its history.
  Future<void> remove(String key) async {
    await _store.changeSetting(_listSetting, (raw) {
      final list = [
        for (final r in _decodeList(raw))
          if (r.key != key) r,
      ];
      return list.isEmpty ? null : _encodeList(list);
    });
    await _store.removeSetting(_historySetting(key));
    await _store.removeSetting('$fleetStationPrefix$key');
  }

  /// Stores what [key] last reported. Does nothing once it's off the list.
  Future<void> saveHealth(String key, FleetHealth health) =>
      _store.changeSetting(_listSetting, (raw) {
        if (raw == null) return null;
        return _encodeList([
          for (final r in _decodeList(raw))
            r.key == key ? r.withHealth(health) : r,
        ]);
      });

  /// The answered polls kept for [key], oldest first.
  Future<List<FleetPoint>> history(String key) async =>
      _decodeHistory(await _store.setting(_historySetting(key)));

  /// The same, again whenever a poll is added.
  Stream<List<FleetPoint>> watchHistory(String key) => _store
      .watchSettingsWithPrefix(_historySetting(key))
      .map((settings) => _decodeHistory(settings['']));

  /// Keeps [point] for [key] and drops what is too old or too many for a
  /// list of [fleetSize] repeaters. Keeps nothing for one off the list.
  Future<void> addPoint(
    String key,
    FleetPoint point, {
    required int fleetSize,
  }) async {
    await _addPoint(key, point, fleetSize);
    // Looked at after writing: a repeater removed at any moment before this
    // is noticed here, and one removed later takes its history along.
    if (!(await load()).any((r) => r.key == key)) {
      await _store.removeSetting(_historySetting(key));
    }
  }

  Future<void> _addPoint(String key, FleetPoint point, int fleetSize) =>
      _store.changeSetting(_historySetting(key), (raw) {
        final cutoff = point.at.subtract(fleetHistoryKeep);
        final all = [
          for (final p in _decodeHistory(raw))
            if (!p.at.isBefore(cutoff)) p,
          point,
        ]..sort((a, b) => a.at.compareTo(b.at));
        final cap = fleetHistoryCap(fleetSize);
        final kept = all.length > cap ? all.sublist(all.length - cap) : all;
        return jsonEncode([
          for (final p in kept)
            [p.at.millisecondsSinceEpoch ~/ 1000, p.batteryMv, p.noiseFloor],
        ]);
      });
}

final fleetStoreProvider = Provider<FleetStore>(
  (ref) => FleetStore(ref.watch(storeProvider)),
);

/// The list, in the order added.
final fleetProvider = StreamProvider<List<FleetRepeater>>(
  (ref) => ref.watch(fleetStoreProvider).watch(),
);

/// One repeater's history, oldest first.
final fleetHistoryProvider = StreamProvider.autoDispose
    .family<List<FleetPoint>, String>(
      (ref, key) => ref.watch(fleetStoreProvider).watchHistory(key),
    );
