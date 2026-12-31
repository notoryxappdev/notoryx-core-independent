/// Battery watch: how full a repeater's battery is, where it is heading, and
/// checks that run by themselves for the repeaters you pick.
///
/// Readings are not stored a second time. They are read from what the app
/// already keeps: telemetry replies (the voltage on channel 1) and status
/// replies.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'battery_curve.dart';
import 'connection.dart';
import 'language.dart';
import 'notifications.dart';
import 'remote_busy.dart';
import 'safety.dart' show safetyClockProvider;
import 'server_history.dart';
import 'telemetry.dart';
import 'zone_alerts.dart' show alertStrings;

export 'battery_curve.dart' show BatteryChemistry;

/// One battery voltage at a moment.
typedef BatteryReading = ({DateTime at, double volts});

/// How long and how many readings count per repeater.
const batteryKeep = Duration(days: 30);
const batteryMaxReadings = 400;

/// A reading this soon after the one before takes its place.
const batteryReplaceWithin = Duration(minutes: 10);

/// Most repeaters with saved choices per radio.
const batteryMaxRepeaters = 128;

/// Volts that can be a real battery reading.
bool batteryVoltsOk(double volts) => volts.isFinite && volts > 0 && volts <= 20;

/// How far ahead of the clock a reading may be before it counts as one
/// saved while the clock was wrong.
const batteryAheadOk = Duration(minutes: 10);

/// The battery readings in [samples] (telemetry replies) and [checks]
/// (status replies), oldest first: the last [batteryKeep] before [now],
/// none from the future, nothing at or before [clearedAt], at most
/// [batteryMaxReadings].
List<BatteryReading> batteryReadings({
  required List<TelemetrySample> samples,
  required List<ServerCheck> checks,
  required DateTime now,
  DateTime? clearedAt,
}) {
  final cutoff = now.subtract(batteryKeep);
  final latest = now.add(batteryAheadOk);
  bool wanted(DateTime at, double volts) =>
      batteryVoltsOk(volts) &&
      !at.isBefore(cutoff) &&
      !at.isAfter(latest) &&
      (clearedAt == null || at.isAfter(clearedAt));

  final all = <BatteryReading>[];
  for (final s in samples) {
    final at = DateTime.fromMillisecondsSinceEpoch(s.at);
    if (at.isBefore(cutoff)) continue;
    for (final r in decodeLpp(s.data)) {
      if (r.channel == 1 && r.kind == LppKind.voltage) {
        if (wanted(at, r.value)) all.add((at: at, volts: r.value));
        break;
      }
    }
  }
  for (final c in checks) {
    final volts = c.batteryMv / 1000;
    if (wanted(c.at, volts)) all.add((at: c.at, volts: volts));
  }
  all.sort((a, b) => a.at.compareTo(b.at));
  return thinBatteryReadings(all);
}

/// Applies the keeping rules to [sorted] readings (oldest first): one that
/// comes within [batteryReplaceWithin] of the last replaces it, and only the
/// newest [batteryMaxReadings] stay.
List<BatteryReading> thinBatteryReadings(List<BatteryReading> sorted) {
  final kept = <BatteryReading>[];
  for (final r in sorted) {
    if (kept.isNotEmpty &&
        r.at.difference(kept.last.at) < batteryReplaceWithin) {
      kept[kept.length - 1] = r;
    } else {
      kept.add(r);
    }
  }
  return kept.length > batteryMaxReadings
      ? kept.sublist(kept.length - batteryMaxReadings)
      : kept;
}

/// How full a battery of [cells] cells in series is at [volts], 0 to 100.
/// With [typed], [chemistry] was picked by the person and its curve is
/// used. Until then it is a plain straight line between empty and full.
double batteryPercent(
  double volts, {
  BatteryChemistry chemistry = BatteryChemistry.nmc,
  int cells = 1,
  bool typed = false,
}) {
  if (typed) return chargeOnCurve(volts / cells, chemistry.curve);
  final empty = chemistry.empty * cells;
  final full = chemistry.full * cells;
  return ((volts - empty) / (full - empty) * 100).clamp(0, 100).toDouble();
}

/// The number of cells in series [volts] points to, or null at 5 V or
/// less, where one cell is the plain answer.
int? suggestBatteryCells(
  double volts, [
  BatteryChemistry chemistry = BatteryChemistry.nmc,
]) {
  if (volts <= 5) return null;
  for (var cells = 2; cells <= 4; cells++) {
    // A freshly charged pack can read a little over full.
    if (volts <= chemistry.full * cells * 1.03) return cells;
  }
  return 4;
}

/// The straight line that fits a battery's last week best.
final class BatteryTrend {
  const BatteryTrend({
    required this.voltsPerDay,
    required this.fit,
    required this.count,
    required this.span,
  });

  /// Rise (above zero) or fall (below zero) in volts per day.
  final double voltsPerDay;

  /// How well the line fits, 0 to 1 (R squared).
  final double fit;

  /// How many readings it stands on, and the time from first to last.
  final int count;
  final Duration span;

  /// Whether the line is solid enough to warn about.
  bool get trusted =>
      count >= 5 && span >= const Duration(days: 1) && fit >= 0.5;

  /// Whether the voltage is going down by more than noise.
  bool get falling => voltsPerDay < -0.0005;
}

/// The readings the trend looks at: the week before the newest one.
const batteryTrendWindow = Duration(days: 7);

/// The least-squares line through the readings of the week before the
/// newest one. Null with fewer than 3 readings or less than 12 hours between
/// the first and the last.
BatteryTrend? batteryTrend(List<BatteryReading> readings) {
  if (readings.isEmpty) return null;
  final newest = readings.last.at;
  final from = newest.subtract(batteryTrendWindow);
  final used = [
    for (final r in readings)
      if (!r.at.isBefore(from)) r,
  ];
  if (used.length < 3) return null;
  final span = used.last.at.difference(used.first.at);
  if (span < const Duration(hours: 12)) return null;

  const msPerDay = 86400000.0;
  final start = used.first.at.millisecondsSinceEpoch;
  final xs = [
    for (final r in used) (r.at.millisecondsSinceEpoch - start) / msPerDay,
  ];
  final n = used.length;
  final meanX = xs.reduce((a, b) => a + b) / n;
  final meanY = used.map((r) => r.volts).reduce((a, b) => a + b) / n;
  var sxx = 0.0, sxy = 0.0, syy = 0.0;
  for (var i = 0; i < n; i++) {
    final dx = xs[i] - meanX;
    final dy = used[i].volts - meanY;
    sxx += dx * dx;
    sxy += dx * dy;
    syy += dy * dy;
  }
  final slope = sxx == 0 ? 0.0 : sxy / sxx;
  // A flat line through flat readings fits them fully.
  final fit = syy < 1e-12
      ? 1.0
      : ((sxy * sxy) / (sxx * syy)).clamp(0, 1).toDouble();
  return BatteryTrend(voltsPerDay: slope, fit: fit, count: n, span: span);
}

/// How a battery is doing, most pressing first.
enum BatteryStatus { low, fallingFast, noRecent, fine, unknown }

/// No reading for this long is "no recent reading".
const batteryStaleAfter = Duration(days: 3);

/// At or under this percent a battery is low.
const batteryLowPercent = 20.0;

/// Empty within this many days, on a trusted trend, is falling fast.
const batteryFallingDays = 7.0;

/// Everything the battery card shows about one repeater.
final class BatterySummary {
  const BatterySummary({
    required this.readings,
    required this.status,
    this.percent,
    this.trend,
    this.daysToEmpty,
    this.longestGap,
  });

  /// Oldest first.
  final List<BatteryReading> readings;
  final BatteryStatus status;

  /// How full, from the newest reading. Null without readings.
  final double? percent;
  final BatteryTrend? trend;

  /// Days until empty at the trend's rate. Null unless it is falling.
  final double? daysToEmpty;

  /// The longest stretch without a reading in the trend's week, when it
  /// is a day or more.
  final Duration? longestGap;

  BatteryReading? get latest => readings.isEmpty ? null : readings.last;

  /// Whether to say when the battery will be empty: only when it is low
  /// or falling fast.
  bool get showDaysToEmpty =>
      daysToEmpty != null &&
      (status == BatteryStatus.low || status == BatteryStatus.fallingFast);
}

/// Works out percent, trend and status from [readings] (oldest first).
BatterySummary summarizeBattery(
  List<BatteryReading> readings, {
  required DateTime now,
  BatteryChemistry chemistry = BatteryChemistry.nmc,
  int cells = 1,
  bool typed = false,
}) {
  if (readings.isEmpty) {
    return const BatterySummary(readings: [], status: BatteryStatus.unknown);
  }
  final latest = readings.last;
  final percent = batteryPercent(
    latest.volts,
    chemistry: chemistry,
    cells: cells,
    typed: typed,
  );
  final trend = batteryTrend(readings);
  double? days;
  if (trend != null && trend.falling && typed) {
    // Volts fall slowly and then all at once, so the days come from how
    // fast the percent goes down.
    final charge = batteryTrend([
      for (final r in readings)
        (
          at: r.at,
          volts: batteryPercent(
            r.volts,
            chemistry: chemistry,
            cells: cells,
            typed: true,
          ),
        ),
    ]);
    if (percent <= 0) {
      days = 0;
    } else if (charge != null && charge.voltsPerDay < 0) {
      days = percent / -charge.voltsPerDay;
    }
  } else if (trend != null && trend.falling) {
    final left = latest.volts - chemistry.empty * cells;
    days = left <= 0 ? 0 : left / -trend.voltsPerDay;
  }

  Duration? gap;
  final from = latest.at.subtract(batteryTrendWindow);
  for (var i = 1; i < readings.length; i++) {
    if (readings[i].at.isBefore(from)) continue;
    final d = readings[i].at.difference(readings[i - 1].at);
    if (d >= const Duration(days: 1) && (gap == null || d > gap)) gap = d;
  }

  final BatteryStatus status;
  if (now.difference(latest.at) >= batteryStaleAfter) {
    status = BatteryStatus.noRecent;
  } else if (percent <= batteryLowPercent) {
    status = BatteryStatus.low;
  } else if (trend != null &&
      trend.trusted &&
      days != null &&
      days <= batteryFallingDays) {
    status = BatteryStatus.fallingFast;
  } else if (trend != null) {
    status = BatteryStatus.fine;
  } else {
    status = BatteryStatus.unknown;
  }
  return BatterySummary(
    readings: readings,
    status: status,
    percent: percent,
    trend: trend,
    daysToEmpty: days,
    longestGap: gap,
  );
}

// Automatic checks

/// The hours between automatic checks a person can pick.
const batteryIntervalChoices = [1, 3, 6, 12, 24];

/// Most automatic checks in any hour, for all repeaters together.
const batteryChecksPerHour = 6;

/// The shortest time between two automatic checks.
const batteryCheckSpacing = Duration(minutes: 2);

/// Which watched repeater to ask now, or null when none is due or the
/// budget is used up. [lastChecks] holds each watched repeater's last check
/// (null for never), [recent] the times of the checks made lately. The most
/// overdue goes first.
String? pickBatteryCheck({
  required DateTime now,
  required Map<String, DateTime?> lastChecks,
  required Duration interval,
  required List<DateTime> recent,
}) {
  final hourAgo = now.subtract(const Duration(hours: 1));
  var inHour = 0;
  for (final t in recent) {
    if (t.isAfter(now)) continue;
    if (now.difference(t) < batteryCheckSpacing) return null;
    if (t.isAfter(hourAgo)) inHour++;
  }
  if (inHour >= batteryChecksPerHour) return null;

  String? best;
  DateTime? bestAt;
  for (final key in lastChecks.keys.toList()..sort()) {
    final last = lastChecks[key];
    // A check that is still to come was noted while the clock was wrong.
    if (last != null && !last.isAfter(now) && now.difference(last) < interval) {
      continue;
    }
    if (best == null) {
      best = key;
      bestAt = last;
    } else if (bestAt != null && (last == null || last.isBefore(bestAt))) {
      best = key;
      bestAt = last;
    }
  }
  return best;
}

// Alerts

/// What battery watch can warn about.
enum BatteryAlert { low, falling, silent }

/// This many automatic checks in a row without an answer is "silent".
const batterySilentAfter = 3;

/// Decides which alerts to raise now. [active] holds the alerts already
/// raised and not yet recovered from; each is raised once until recovery,
/// and "falling" is never raised while "low" is active.
({List<BatteryAlert> raise, Set<BatteryAlert> active}) batteryAlertStep({
  required Set<BatteryAlert> active,
  required BatterySummary summary,
  required int misses,
}) {
  final next = {...active};
  final raise = <BatteryAlert>[];

  if (misses >= batterySilentAfter) {
    if (next.add(BatteryAlert.silent)) raise.add(BatteryAlert.silent);
  } else if (misses == 0) {
    next.remove(BatteryAlert.silent);
  }

  switch (summary.status) {
    case BatteryStatus.low:
      if (next.add(BatteryAlert.low)) raise.add(BatteryAlert.low);
    case BatteryStatus.fallingFast:
      next.remove(BatteryAlert.low);
      if (next.add(BatteryAlert.falling) &&
          !active.contains(BatteryAlert.low)) {
        raise.add(BatteryAlert.falling);
      }
    case BatteryStatus.fine:
      next
        ..remove(BatteryAlert.low)
        ..remove(BatteryAlert.falling);
    case BatteryStatus.noRecent || BatteryStatus.unknown:
      // Nothing new is known, so nothing recovers.
      break;
  }
  // Low covers falling: once low was announced, falling stays quiet.
  if (next.contains(BatteryAlert.low)) next.add(BatteryAlert.falling);
  return (raise: raise, active: next);
}

// What is saved

/// The choices made for one repeater, and how its checks went.
final class BatteryEntry {
  const BatteryEntry({
    this.chemistry = BatteryChemistry.nmc,
    this.typed = false,
    this.cells,
    this.watched = false,
    this.lastCheck,
    this.misses = 0,
    this.alerted = const {},
    this.clearedAt,
  });

  final BatteryChemistry chemistry;

  /// Whether the person picked [chemistry]. Without that it only stands in,
  /// and the percent is worked out the simple way.
  final bool typed;

  /// Cells in series, 1 to 4. Null until the person picks, which counts
  /// as 1.
  final int? cells;

  /// Whether it is checked automatically and may raise alerts.
  final bool watched;

  /// When it was last asked automatically.
  final DateTime? lastCheck;

  /// Automatic checks in a row that got no answer.
  final int misses;
  final Set<BatteryAlert> alerted;

  /// Readings up to here are left out: "clear history" without deleting
  /// the telemetry and status history other pages show.
  final DateTime? clearedAt;

  int get cellCount => cells ?? 1;

  BatteryEntry copyWith({
    BatteryChemistry? chemistry,
    bool? typed,
    int? cells,
    bool? watched,
    DateTime? lastCheck,
    int? misses,
    Set<BatteryAlert>? alerted,
    DateTime? clearedAt,
  }) => BatteryEntry(
    chemistry: chemistry ?? this.chemistry,
    typed: typed ?? (chemistry != null || this.typed),
    cells: cells ?? this.cells,
    watched: watched ?? this.watched,
    lastCheck: lastCheck ?? this.lastCheck,
    misses: misses ?? this.misses,
    alerted: alerted ?? this.alerted,
    clearedAt: clearedAt ?? this.clearedAt,
  );

  String encode() => jsonEncode({
    'chem': chemistry.id,
    if (typed) 'typed': true,
    'cells': ?cells,
    'watch': watched,
    'last': ?lastCheck?.millisecondsSinceEpoch,
    'miss': misses,
    'alerted': [for (final a in alerted) a.name],
    'cleared': ?clearedAt?.millisecondsSinceEpoch,
  });

  static BatteryEntry decode(String? raw) {
    if (raw == null || raw.isEmpty) return const BatteryEntry();
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const BatteryEntry();
      DateTime? time(Object? v) =>
          v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
      final cells = m['cells'];
      final miss = m['miss'];
      final alerted = m['alerted'];
      return BatteryEntry(
        chemistry: BatteryChemistry.from(m['chem']),
        // Earlier versions always wrote a type, the first one when nobody
        // picked. Any other was picked.
        typed:
            m['typed'] == true ||
            BatteryChemistry.from(m['chem']) != BatteryChemistry.nmc,
        cells: cells is int ? cells.clamp(1, 4) : null,
        watched: m['watch'] == true,
        lastCheck: time(m['last']),
        misses: miss is int && miss > 0 ? miss : 0,
        alerted: {
          if (alerted is List)
            for (final a in BatteryAlert.values)
              if (alerted.contains(a.name)) a,
        },
        clearedAt: time(m['cleared']),
      );
    } on FormatException {
      return const BatteryEntry();
    }
  }
}

/// Choices that hold for every repeater.
final class BatteryWatchSettings {
  const BatteryWatchSettings({this.hours = 6, this.alerts = true});

  /// Hours between automatic checks of one repeater.
  final int hours;

  /// Whether battery watch may notify.
  final bool alerts;

  static const key = 'battery_watch_settings_v1';

  Duration get interval => Duration(hours: hours);

  String encode() => jsonEncode({'hours': hours, 'alerts': alerts});

  static BatteryWatchSettings decode(String? raw) {
    if (raw == null) return const BatteryWatchSettings();
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const BatteryWatchSettings();
      final hours = m['hours'];
      return BatteryWatchSettings(
        hours: batteryIntervalChoices.contains(hours) ? hours as int : 6,
        alerts: m['alerts'] != false,
      );
    } on FormatException {
      return const BatteryWatchSettings();
    }
  }
}

String _entryPrefix(String radioKey) => 'battery_watch_v1:$radioKey:';

/// Where status replies are kept; the same key lib/app/server_history.dart
/// writes.
String _serverChecksKey(String radioKey, String nodeKey) =>
    'server_status_v1:$radioKey:$nodeKey';

/// Reads and saves battery watch's own choices.
final class BatteryWatchStore {
  const BatteryWatchStore(this._store);

  final MeshStore _store;

  Future<BatteryWatchSettings> settings() async => BatteryWatchSettings.decode(
    await _store.setting(BatteryWatchSettings.key),
  );

  Future<void> saveSettings(BatteryWatchSettings s) =>
      _store.saveSetting(BatteryWatchSettings.key, s.encode());

  static const _recentKey = 'battery_watch_recent_v1';

  /// When automatic checks were made in the hour before [now], on any
  /// radio. Saved, so the limits hold when the app starts again.
  Future<List<DateTime>> recentChecks(DateTime now) async {
    Object? stored;
    try {
      stored = jsonDecode(await _store.setting(_recentKey) ?? '[]');
    } on FormatException {
      return const [];
    }
    final all = [
      if (stored is List)
        for (final ms in stored)
          if (ms is int) DateTime.fromMillisecondsSinceEpoch(ms),
    ];
    return [
      for (final t in all)
        if (!t.isAfter(now) && now.difference(t) <= const Duration(hours: 1)) t,
    ];
  }

  Future<void> saveRecentChecks(List<DateTime> checks) => _store.saveSetting(
    _recentKey,
    jsonEncode([for (final t in checks) t.millisecondsSinceEpoch]),
  );

  /// The keys of [radioKey]'s contacts.
  Future<Set<String>> contactKeys(String radioKey) async => {
    for (final c in await _store.contacts(radioKey)) c.publicKey,
  };

  /// Every repeater with saved choices on [radioKey], by its key.
  Future<Map<String, BatteryEntry>> entries(String radioKey) async => {
    for (final MapEntry(:key, :value)
        in (await _store.watchSettingsWithPrefix(_entryPrefix(radioKey)).first)
            .entries)
      key: BatteryEntry.decode(value),
  };

  Future<BatteryEntry> entry(String radioKey, String nodeKey) async =>
      BatteryEntry.decode(
        await _store.setting('${_entryPrefix(radioKey)}$nodeKey'),
      );

  /// Changes one repeater's entry from what is saved now. Returns false,
  /// changing nothing, when it would be one more than
  /// [batteryMaxRepeaters] and no unwatched entry can make room.
  Future<bool> change(
    String radioKey,
    String nodeKey,
    BatteryEntry Function(BatteryEntry now) change,
  ) async {
    final key = '${_entryPrefix(radioKey)}$nodeKey';
    if (await _store.setting(key) == null) {
      final all = await entries(radioKey);
      if (all.length >= batteryMaxRepeaters) {
        final spare = all.entries
            .where((e) => !e.value.watched)
            .map((e) => e.key)
            .firstOrNull;
        if (spare == null) return false;
        await _store.removeSetting('${_entryPrefix(radioKey)}$spare');
      }
    }
    await _store.changeSetting(
      key,
      (now) => change(BatteryEntry.decode(now)).encode(),
    );
    return true;
  }

  /// The readings known for one repeater, oldest first.
  Future<List<BatteryReading>> readings(
    String radioKey,
    String nodeKey, {
    required DateTime now,
    DateTime? clearedAt,
  }) async => batteryReadings(
    samples: await _store.watchTelemetry(radioKey, nodeKey).first,
    checks: await loadServerChecks(_store, radioKey, nodeKey),
    now: now,
    clearedAt: clearedAt,
  );
}

final batteryWatchStoreProvider = Provider<BatteryWatchStore>(
  (ref) => BatteryWatchStore(ref.watch(storeProvider)),
);

/// The choices for every repeater, as they change.
final batteryWatchSettingsProvider = StreamProvider<BatteryWatchSettings>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(BatteryWatchSettings.key)
      .map((m) => BatteryWatchSettings.decode(m[''])),
);

/// A radio's saved repeater entries by repeater key, as they change.
final batteryEntriesProvider =
    StreamProvider.family<Map<String, BatteryEntry>, String>(
      (ref, radioKey) => ref
          .watch(storeProvider)
          .watchSettingsWithPrefix(_entryPrefix(radioKey))
          .map(
            (m) => {
              for (final MapEntry(:key, :value) in m.entries)
                key: BatteryEntry.decode(value),
            },
          ),
    );

/// The repeaters of a radio that have at least one status reply kept.
final batteryStatusNodesProvider = StreamProvider.family<Set<String>, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_serverChecksKey(radioKey, ''))
      .map((m) => m.keys.toSet()),
);

/// A repeater's kept status replies, as they change.
final batteryServerChecksProvider =
    StreamProvider.family<
      List<ServerCheck>,
      ({String radioKey, String nodeKey})
    >((ref, id) {
      final store = ref.watch(storeProvider);
      return store
          .watchSettingsWithPrefix(_serverChecksKey(id.radioKey, id.nodeKey))
          .asyncMap((_) => loadServerChecks(store, id.radioKey, id.nodeKey));
    });

/// One repeater's battery, worked out from what is stored. Null while
/// loading.
final batterySummaryProvider =
    Provider.family<BatterySummary?, ({String radioKey, String nodeKey})>((
      ref,
      id,
    ) {
      final samples = ref.watch(telemetryHistoryProvider(id)).value;
      final checks = ref.watch(batteryServerChecksProvider(id)).value;
      final entries = ref.watch(batteryEntriesProvider(id.radioKey)).value;
      if (samples == null || checks == null || entries == null) return null;
      final entry = entries[id.nodeKey] ?? const BatteryEntry();
      final now = ref.watch(safetyClockProvider)();
      return summarizeBattery(
        batteryReadings(
          samples: samples,
          checks: checks,
          now: now,
          clearedAt: entry.clearedAt,
        ),
        now: now,
        chemistry: entry.chemistry,
        cells: entry.cellCount,
        typed: entry.typed,
      );
    });

/// One row of the battery watch page.
typedef BatteryRow = ({
  String nodeKey,
  String name,
  BatteryEntry entry,
  BatterySummary summary,
});

/// Whether a contact of this type can be watched: repeaters and room
/// servers answer status and telemetry requests the same way.
bool batteryWatchable(int type) =>
    type == NodeType.repeater.value || type == NodeType.room.value;

/// The order of the cards: low, falling, no recent reading, fine, unknown,
/// then by name.
int compareBatteryRows(BatteryRow a, BatteryRow b) {
  final byStatus = a.summary.status.index.compareTo(b.summary.status.index);
  if (byStatus != 0) return byStatus;
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// The repeaters to show for a radio: every watched one and every one with
/// a reading, in the page's order. Null while loading.
final batteryRowsProvider = Provider.family<List<BatteryRow>?, String>((
  ref,
  radioKey,
) {
  final contacts = ref.watch(contactsProvider(radioKey)).value;
  final entries = ref.watch(batteryEntriesProvider(radioKey)).value;
  final withTelemetry = ref.watch(latestTelemetryProvider(radioKey)).value;
  final withStatus = ref.watch(batteryStatusNodesProvider(radioKey)).value;
  if (contacts == null ||
      entries == null ||
      withTelemetry == null ||
      withStatus == null) {
    return null;
  }
  final rows = <BatteryRow>[];
  for (final c in contacts) {
    if (!batteryWatchable(c.type)) continue;
    final entry = entries[c.publicKey] ?? const BatteryEntry();
    final mayHaveReadings =
        withTelemetry.containsKey(c.publicKey) ||
        withStatus.contains(c.publicKey);
    if (!entry.watched && !mayHaveReadings) continue;
    final summary = ref.watch(
      batterySummaryProvider((radioKey: radioKey, nodeKey: c.publicKey)),
    );
    if (summary == null) continue;
    if (!entry.watched && summary.readings.isEmpty) continue;
    rows.add((
      nodeKey: c.publicKey,
      name: c.name,
      entry: entry,
      summary: summary,
    ));
  }
  return rows..sort(compareBatteryRows);
});

// The runner

/// How often the runner looks for a repeater that is due.
final batteryTickProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 1),
);

/// Title and text of a battery notification.
({String title, String body}) batteryAlertText(
  AppLocalizations l10n,
  BatteryAlert alert,
  String name,
  BatterySummary summary,
) => (
  title: l10n.battAlertTitle,
  body: switch (alert) {
    BatteryAlert.low => l10n.battAlertLow(name, (summary.percent ?? 0).round()),
    BatteryAlert.falling => l10n.battAlertFalling(
      name,
      math.max(1, (summary.daysToEmpty ?? 0).round()),
    ),
    BatteryAlert.silent => l10n.battAlertSilent(name, batterySilentAfter),
  },
);

/// Runs the automatic checks and raises the alerts.
///
/// While a radio is connected it looks once every [batteryTickProvider] for
/// the watched repeater that is most overdue and sends it one telemetry
/// request. Nothing is sent to log in: a repeater only answers someone who
/// is already logged in.
final class BatteryWatchRunner {
  BatteryWatchRunner(this._ref);

  final Ref _ref;
  bool _busy = false;
  Future<void>? _queue;

  BatteryWatchStore get _watch => _ref.read(batteryWatchStoreProvider);
  DateTime _now() => _ref.read(safetyClockProvider)();

  /// Looks for a repeater that is due and asks it. Returns the key of the
  /// repeater asked, or null when nothing was sent.
  Future<String?> tick() async {
    if (_busy || !_ref.mounted) return null;
    final state = _ref.read(connectionProvider);
    if (state is! Connected || state.sync.session.away != null) return null;
    _busy = true;
    try {
      final radioKey = state.radio.key;
      final watch = _watch;
      final entries = await watch.entries(radioKey);
      final settings = await watch.settings();
      final contacts = await watch.contactKeys(radioKey);
      final recent = await watch.recentChecks(_now());
      // The app may have closed while the database answered.
      if (!_ref.mounted) return null;
      final now = _now();
      final nodeKey = pickBatteryCheck(
        now: now,
        lastChecks: {
          for (final MapEntry(:key, :value) in entries.entries)
            // The radio can't ask one that is no longer a contact.
            if (value.watched && contacts.contains(key)) key: value.lastCheck,
        },
        interval: settings.interval,
        recent: recent,
      );
      if (nodeKey == null) return null;
      final remote = _ref.read(remoteBusyProvider.notifier);
      if (!remote.take(this)) return null; // still due at the next look
      final bool answered;
      try {
        await watch.saveRecentChecks([...recent, now]);
        await watch.change(
          radioKey,
          nodeKey,
          (e) => e.copyWith(lastCheck: now),
        );
        answered =
            await state.sync.requestTelemetry(PublicKey.fromHex(nodeKey)) !=
            null;
      } on RadioRequestException catch (e) {
        // It was never asked, so its silence says nothing.
        if (_ref.mounted) {
          _ref.read(connectionLogProvider).add('battery watch: $e');
        }
        return nodeKey;
      } finally {
        remote.release(this);
      }
      if (!_ref.mounted) return nodeKey;
      await noteResult(radioKey, nodeKey, answered: answered);
      return nodeKey;
    } finally {
      _busy = false;
    }
  }

  /// Records that [nodeKey] answered (or didn't) and raises what is due.
  /// Calls run one after another, so each sees what the one before saved.
  Future<void> noteResult(
    String radioKey,
    String nodeKey, {
    required bool answered,
  }) {
    final before = _queue;
    final turn = before == null
        ? _note(radioKey, nodeKey, answered)
        : before.then((_) => _note(radioKey, nodeKey, answered));
    _queue = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }

  Future<void> _note(String radioKey, String nodeKey, bool answered) async {
    if (!_ref.mounted) return;
    final watch = _watch;
    final before = await watch.entry(radioKey, nodeKey);
    if (!before.watched || !_ref.mounted) return;
    final now = _now();
    final misses = answered ? 0 : before.misses + 1;
    final summary = summarizeBattery(
      await watch.readings(
        radioKey,
        nodeKey,
        now: now,
        clearedAt: before.clearedAt,
      ),
      now: now,
      chemistry: before.chemistry,
      cells: before.cellCount,
      typed: before.typed,
    );
    final step = batteryAlertStep(
      active: before.alerted,
      summary: summary,
      misses: misses,
    );
    await watch.change(
      radioKey,
      nodeKey,
      (e) => e.copyWith(misses: misses, alerted: step.active),
    );
    if (step.raise.isEmpty || !(await watch.settings()).alerts) return;
    if (!_ref.mounted) return;
    final store = _ref.read(storeProvider);
    final name =
        (await store.contact(radioKey, nodeKey))?.name ??
        nodeKey.substring(0, math.min(8, nodeKey.length));
    if (!_ref.mounted) return;
    final l10n = alertStrings(_ref.read(languageProvider).value);
    for (final alert in step.raise) {
      final text = batteryAlertText(l10n, alert, name, summary);
      unawaited(
        _ref
            .read(messageNotifierProvider)
            .show(
              id: '$nodeKey|battery|${alert.name}'.hashCode & 0x7fffffff,
              title: text.title,
              body: text.body,
              chat: (
                thread: Threads.direct(nodeKey),
                title: name,
                isChannel: false,
              ),
              kind: AlertKind.mesh,
              radioKey: radioKey,
            ),
      );
    }
  }
}

final batteryWatchRunnerProvider = Provider<BatteryWatchRunner>(
  (ref) => BatteryWatchRunner(ref),
);

/// Keeps the automatic checks going while the app runs, and looks at every
/// new telemetry reply from a watched repeater, however it was asked for.
final batteryWatchProvider = Provider<void>((ref) {
  final runner = ref.watch(batteryWatchRunnerProvider);
  final store = ref.watch(storeProvider);
  final timer = Timer.periodic(
    ref.watch(batteryTickProvider),
    // A check cut short by the app closing has nobody to tell.
    (_) => runner.tick().ignore(),
  );
  int? lastId;
  final sub = store.watchNewestTelemetry().listen((sample) {
    if (sample == null) return;
    final first = lastId == null;
    if (sample.id == lastId) return;
    lastId = sample.id;
    // What was saved before the app started was looked at then.
    if (first) return;
    runner.noteResult(sample.radioKey, sample.nodeKey, answered: true).ignore();
  });
  ref.onDispose(() {
    timer.cancel();
    unawaited(sub.cancel());
  });
});
