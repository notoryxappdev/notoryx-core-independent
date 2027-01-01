/// The paths heard on each of the last days, so the path graph can show
/// today or this week. The list of all paths only knows how often each was
/// heard in total, so this is counted beside it from the day it began.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

/// Setting key prefix; the radio's key follows.
const pathDaysPrefix = 'path_days:';

/// How many days are kept, today included.
const pathDaysKept = 7;

/// The most different paths kept for one day.
const maxPathsPerDay = 250;

/// How long what was heard may wait in memory before it is saved with the
/// next packet.
const pathDaysSaveEvery = Duration(minutes: 1);

/// The stretch of time the path graph shows.
enum PathPeriod {
  today(1),
  week(pathDaysKept),
  all(null);

  const PathPeriod(this.days);

  /// How many days, today included, or null for everything.
  final int? days;
}

/// One path on one day.
typedef PathTally = ({int count, int hashBytes, double? snr});

/// What was heard on each day, by day and then by path.
final class PathDays {
  const PathDays({this.days = const {}, this.since});

  final Map<String, Map<String, PathTally>> days;

  /// The day the counting began.
  final String? since;

  /// The name of the day [at] is in, where the person is.
  static String dayOf(DateTime at) {
    final d = at.toLocal();
    return '${d.year}-${'${d.month}'.padLeft(2, '0')}-'
        '${'${d.day}'.padLeft(2, '0')}';
  }

  /// The names of the last [count] days up to [now], oldest first.
  static List<String> lastDays(DateTime now, int count) {
    final d = now.toLocal();
    return [
      for (var back = count - 1; back >= 0; back--)
        // By the calendar, so a day with 23 or 25 hours is one day too.
        dayOf(DateTime(d.year, d.month, d.day - back, 12)),
    ];
  }

  /// This with the path [hops] heard once more at [now].
  PathDays withHeard(
    String hops, {
    required int hashBytes,
    required double? snr,
    required DateTime now,
  }) {
    final kept = lastDays(now, pathDaysKept);
    final today = {...?days[kept.last]};
    final count = (today.remove(hops)?.count ?? 0) + 1;
    if (today.length >= maxPathsPerDay) {
      // The one heard least, and the longest ago among those, makes room.
      final least = today.entries.reduce(
        (a, b) => b.value.count < a.value.count ? b : a,
      );
      today.remove(least.key);
    }
    today[hops] = (
      count: count,
      hashBytes: hashBytes,
      snr: snr != null && snr.isFinite ? snr : null,
    );
    return PathDays(
      since: since ?? kept.last,
      days: {
        for (final day in kept) day: ?(day == kept.last ? today : days[day]),
      },
    );
  }

  /// The paths of [period] up to [now] as rows, added up over its days.
  /// [PathPeriod.all] isn't kept here.
  List<HeardPathRow> rows(String radioKey, PathPeriod period, DateTime now) {
    final sum = <String, PathTally>{};
    for (final day in lastDays(now, period.days ?? 0)) {
      for (final MapEntry(:key, :value) in (days[day] ?? const {}).entries) {
        sum[key] = (
          count: (sum[key]?.count ?? 0) + value.count,
          hashBytes: value.hashBytes,
          snr: value.snr ?? sum[key]?.snr,
        );
      }
    }
    return [
      for (final MapEntry(:key, :value) in sum.entries)
        HeardPathRow(
          id: 0,
          radioKey: radioKey,
          hops: key,
          hashBytes: value.hashBytes,
          count: value.count,
          lastSnr: value.snr,
          lastAt: 0,
        ),
    ];
  }

  /// The day the counting began when that is after the start of [period],
  /// so that it can be said.
  String? startsLate(PathPeriod period, DateTime now) {
    final days = period.days;
    if (days == null) return null;
    final began = since ?? dayOf(now);
    return began.compareTo(lastDays(now, days).first) > 0 ? began : null;
  }

  String toJson() => jsonEncode({
    'since': since,
    'days': {
      for (final MapEntry(key: day, value: paths) in days.entries)
        day: {
          for (final MapEntry(:key, :value) in paths.entries)
            key: [value.count, value.hashBytes, value.snr],
        },
    },
  });

  static PathDays fromJson(String? raw) {
    if (raw == null) return const PathDays();
    try {
      final json = jsonDecode(raw);
      if (json case {'since': final String? since, 'days': final Map days}) {
        return PathDays(
          since: since,
          days: {
            for (final MapEntry(key: day, value: paths) in days.entries)
              if (paths is Map)
                '$day': {
                  for (final MapEntry(:key, :value) in paths.entries)
                    if (value case [
                      final int count,
                      final int hashBytes,
                      final num? snr,
                    ])
                      '$key': (
                        count: count,
                        hashBytes: hashBytes,
                        snr: snr?.toDouble(),
                      ),
                },
          },
        );
      }
    } on FormatException {
      // Unreadable: it counts from now.
    }
    return const PathDays();
  }
}

/// The counts of one radio, by its key.
final pathDaysProvider =
    AsyncNotifierProvider.family<PathDaysKeeper, PathDays, String>(
      PathDaysKeeper.new,
    );

class PathDaysKeeper extends AsyncNotifier<PathDays> {
  PathDaysKeeper(this.radioKey);

  final String radioKey;
  DateTime? _saved;
  late MeshStore _store;

  @override
  Future<PathDays> build() async {
    _store = ref.watch(storeProvider);
    return PathDays.fromJson(await _store.setting('$pathDaysPrefix$radioKey'));
  }

  /// Counts the path [hops], heard at [now]. It is saved at most once every
  /// [pathDaysSaveEvery]; what came since the last time is lost when the app
  /// is closed in between.
  Future<void> heard(
    String hops, {
    required int hashBytes,
    required double? snr,
    required DateTime now,
  }) async {
    final before = await future;
    if (!ref.mounted) return;
    final next = (state.value ?? before).withHeard(
      hops,
      hashBytes: hashBytes,
      snr: snr,
      now: now,
    );
    state = AsyncData(next);
    if (_saved != null && now.difference(_saved!).abs() < pathDaysSaveEvery) {
      return;
    }
    _saved = now;
    await _store.saveSetting('$pathDaysPrefix$radioKey', next.toJson());
  }

  /// Forgets every day and starts counting again.
  Future<void> clear() async {
    await future;
    await _store.removeSetting('$pathDaysPrefix$radioKey');
    _saved = null;
    if (ref.mounted) state = const AsyncData(PathDays());
  }
}
