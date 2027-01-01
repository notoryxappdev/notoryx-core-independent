/// A repeater's report card: a plain summary of the status checks and
/// neighbour lists kept on the phone. No grades or scores, only what was
/// seen.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'language.dart';
import '../data/data.dart';
import 'server_history.dart';

/// When one neighbour was first and last heard by a repeater, as far as
/// this phone has seen in its neighbour lists.
typedef NeighbourSeen = ({DateTime first, DateTime last});

/// What the checks and neighbour lists add up to.
typedef RepeaterReport = ({
  /// How many status checks are kept.
  int checks,

  /// Days from the first kept check to the last, counting both.
  int days,

  /// Times the repeater's up time went backwards between two checks.
  int restarts,

  /// The longest up time any check reported, in seconds.
  int longestUpSeconds,

  /// Battery at the newest check, the lowest seen, and how it moved per
  /// week, all in millivolts. The change needs a day between the first and
  /// last reading.
  int? batteryNow,
  int? batteryLowest,
  double? batteryPerWeek,

  /// Noise floor in dBm: the average, and the worst (the highest).
  double? noiseAverage,
  int? noiseWorst,

  /// Errors counted since the first check, added up across restarts.
  int newErrors,

  /// Neighbours ever listed, those first listed in the last 7 days, and
  /// those not heard in the last 7 days.
  int neighbours,
  int newNeighbours,
  int quietNeighbours,
});

/// How far back "new" and "not heard" look for neighbours.
const reportNeighbourWindow = Duration(days: 7);

/// Sums up [checks] (in any order) and [neighbours] as of [now].
RepeaterReport repeaterReport(
  List<ServerCheck> checks,
  Map<String, NeighbourSeen> neighbours,
  DateTime now,
) {
  final sorted = [...checks]..sort((a, b) => a.at.compareTo(b.at));
  var restarts = 0;
  var longestUp = 0;
  var newErrors = 0;
  var noiseSum = 0;
  int? noiseWorst;
  int? batteryLowest;
  ServerCheck? firstBattery;
  ServerCheck? lastBattery;
  for (var i = 0; i < sorted.length; i++) {
    final c = sorted[i];
    if (c.upSeconds > longestUp) longestUp = c.upSeconds;
    noiseSum += c.noiseFloor;
    if (noiseWorst == null || c.noiseFloor > noiseWorst) {
      noiseWorst = c.noiseFloor;
    }
    // A reading of nothing means the board cannot measure its battery.
    if (c.batteryMv > 0) {
      firstBattery ??= c;
      lastBattery = c;
      if (batteryLowest == null || c.batteryMv < batteryLowest) {
        batteryLowest = c.batteryMv;
      }
    }
    if (i == 0) continue;
    final before = sorted[i - 1];
    final restarted = c.upSeconds < before.upSeconds;
    if (restarted) restarts++;
    // The count starts again from nothing after a restart.
    newErrors += restarted || c.errors < before.errors
        ? c.errors
        : c.errors - before.errors;
  }
  double? perWeek;
  if (firstBattery != null && lastBattery != null) {
    final span = lastBattery.at.difference(firstBattery.at);
    if (span >= const Duration(days: 1)) {
      perWeek =
          (lastBattery.batteryMv - firstBattery.batteryMv) /
          (span.inSeconds / const Duration(days: 7).inSeconds);
    }
  }
  final since = now.subtract(reportNeighbourWindow);
  return (
    checks: sorted.length,
    days: sorted.isEmpty
        ? 0
        : sorted.last.at.difference(sorted.first.at).inDays + 1,
    restarts: restarts,
    longestUpSeconds: longestUp,
    batteryNow: lastBattery?.batteryMv,
    batteryLowest: batteryLowest,
    batteryPerWeek: perWeek,
    noiseAverage: sorted.isEmpty ? null : noiseSum / sorted.length,
    noiseWorst: noiseWorst,
    newErrors: newErrors,
    neighbours: neighbours.length,
    newNeighbours: neighbours.values
        .where((n) => n.first.isAfter(since))
        .length,
    quietNeighbours: neighbours.values
        .where((n) => !n.last.isAfter(since))
        .length,
  );
}

/// [checks] as a CSV file, oldest first, with times in UTC.
String reportCsv(List<ServerCheck> checks) {
  final sorted = [...checks]..sort((a, b) => a.at.compareTo(b.at));
  final out = StringBuffer(
    'time_utc,battery_v,rssi_dbm,snr_db,noise_floor_dbm,errors,uptime_s\r\n',
  );
  for (final c in sorted) {
    out
      ..write(c.at.toUtc().toIso8601String())
      ..write(',${(c.batteryMv / 1000).toStringAsFixed(3)}')
      ..write(',${c.rssi},${c.snr.toStringAsFixed(2)},${c.noiseFloor}')
      ..write(',${c.errors},${c.upSeconds}\r\n');
  }
  return out.toString();
}

/// A file name for [name]'s checks that every phone and computer accepts.
String reportFileName(String name) {
  final safe = name
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return '${safe.isEmpty ? 'repeater' : safe}-checks.csv';
}

/// Saves a report file. Gives whether it was saved. Tests replace this.
final reportFileSaverProvider =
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

/// How often the status check repeats while that is switched on and the
/// repeater's page is open.
final reportRepeatEveryProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 15),
);

// Neighbours kept over time

/// The most neighbours remembered for one repeater, and for how long after
/// they were last heard.
const reportNeighboursMax = 200;
const reportNeighboursKeep = Duration(days: 30);

/// The most repeaters whose history is kept. Checking one more drops the
/// history of the one checked longest ago.
const reportRepeatersMax = 128;

String _neighboursKey(String radioKey, String nodeKey) =>
    'rcard_neighbours_v1:$radioKey:$nodeKey';
const _indexKey = 'rcard_index_v1';

Map<String, NeighbourSeen> _decodeNeighbours(String? raw) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final json = jsonDecode(raw);
    if (json is! Map) return {};
    return {
      for (final e in json.entries)
        if (e.value case [final int first, final int last])
          '${e.key}': (
            first: DateTime.fromMillisecondsSinceEpoch(first),
            last: DateTime.fromMillisecondsSinceEpoch(last),
          ),
    };
  } on FormatException {
    return {};
  }
}

/// The neighbours remembered for [nodeKey] on [radioKey], by key prefix.
Future<Map<String, NeighbourSeen>> loadNeighboursSeen(
  MeshStore store,
  String radioKey,
  String nodeKey,
) async =>
    _decodeNeighbours(await store.setting(_neighboursKey(radioKey, nodeKey)));

/// Remembers a neighbour list that arrived at [at]. [heard] has each
/// neighbour's key prefix and how many seconds before [at] the repeater
/// last heard it.
Future<void> keepNeighboursSeen(
  MeshStore store,
  String radioKey,
  String nodeKey,
  Iterable<({String prefix, int secondsAgo})> heard,
  DateTime at,
) async {
  final cutoff = at.subtract(reportNeighboursKeep);
  await store.changeSetting(_neighboursKey(radioKey, nodeKey), (now) {
    final all = _decodeNeighbours(now);
    for (final n in heard) {
      final last = at.subtract(Duration(seconds: n.secondsAgo));
      final known = all[n.prefix];
      all[n.prefix] = (
        first: known?.first ?? at,
        last: known != null && known.last.isAfter(last) ? known.last : last,
      );
    }
    final kept =
        all.entries.where((e) => !e.value.last.isBefore(cutoff)).toList()
          ..sort((a, b) => b.value.last.compareTo(a.value.last));
    if (kept.isEmpty) return null;
    return jsonEncode({
      for (final e in kept.take(reportNeighboursMax))
        e.key: [
          e.value.first.millisecondsSinceEpoch,
          e.value.last.millisecondsSinceEpoch,
        ],
    });
  });
  await noteRepeaterChecked(store, radioKey, nodeKey, at);
}

/// Notes that [nodeKey] was checked at [at], and drops the status and
/// neighbour history of the repeaters checked longest ago once more than
/// [reportRepeatersMax] have any.
Future<void> noteRepeaterChecked(
  MeshStore store,
  String radioKey,
  String nodeKey,
  DateTime at,
) async {
  final dropped = <String>[];
  await store.changeSetting(_indexKey, (now) {
    final index = <String, int>{};
    try {
      final json = now == null ? null : jsonDecode(now);
      if (json is Map) {
        for (final e in json.entries) {
          if (e.value case final int ms) index['${e.key}'] = ms;
        }
      }
    } on FormatException {
      // Start the list again.
    }
    index['$radioKey:$nodeKey'] = at.millisecondsSinceEpoch;
    final newestFirst = index.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    dropped.addAll(newestFirst.skip(reportRepeatersMax).map((e) => e.key));
    return jsonEncode({
      for (final e in newestFirst.take(reportRepeatersMax)) e.key: e.value,
    });
  });
  for (final id in dropped) {
    await store.removeSetting('server_status_v1:$id');
    await store.removeSetting('rcard_neighbours_v1:$id');
  }
}

/// A length of time in a few short words: "3 d 4 h", "2 h 5 min", "40 s".
String spanText(int seconds) {
  final d = Duration(seconds: seconds);
  if (d.inDays > 0) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes > 0) return '${d.inMinutes} min';
  return '${d.inSeconds} s';
}
