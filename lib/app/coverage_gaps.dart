/// Coverage gaps: where the person's own direct messages got through and
/// where they didn't, counted by hexagon and day. Kept on this phone only.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart' show TextType;
import 'connection.dart';
import 'cover_mode.dart';
import 'coverage_sharing.dart';
import 'safety.dart';

/// The settings key the counts are kept under.
const coverageGapsKey = 'coverage_gaps';

/// How long counts are kept, and how many at most.
const gapKeep = Duration(days: 30);
const gapEntriesMax = 3000;

/// How old a position may be to say where a message was sent from.
const gapFixMaxAge = Duration(minutes: 10);

/// How many of the worst places are listed.
const gapWorstMax = 8;

/// The fewest messages from a place before it is judged.
const gapMinSends = 2;

/// Messages sent from one hexagon on one UTC day.
@immutable
final class GapDay {
  const GapDay({
    required this.cell,
    required this.day,
    this.delivered = 0,
    this.failed = 0,
  });

  /// Reads a saved count, or gives null if [j] isn't one.
  static GapDay? fromJson(Object? j) => switch (j) {
    {
      'c': final String cell,
      'd': final int day,
      'ok': final int delivered,
      'no': final int failed,
    } =>
      GapDay(cell: cell, day: day, delivered: delivered, failed: failed),
    _ => null,
  };

  final String cell;

  /// Days since 1 January 1970, UTC.
  final int day;
  final int delivered;
  final int failed;

  Map<String, Object?> toJson() => {
    'c': cell,
    'd': day,
    'ok': delivered,
    'no': failed,
  };
}

/// The UTC day holding [at], as [GapDay.day].
int gapDay(DateTime at) =>
    at.toUtc().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

/// Reads the saved counts, leaving out those older than [gapKeep].
List<GapDay> readGaps(String? raw, DateTime now) {
  if (raw == null) return const [];
  final oldest = gapDay(now) - gapKeep.inDays;
  try {
    final json = jsonDecode(raw);
    if (json is! List) return const [];
    return [
      for (final j in json)
        if (GapDay.fromJson(j) case final g? when g.day > oldest) g,
    ];
  } on FormatException {
    return const []; // damaged: start again
  }
}

/// [gaps] with one message added for [cell] on [day], or taken away again
/// with a [step] of -1. The oldest days go when there are too many.
List<GapDay> countGap(
  List<GapDay> gaps, {
  required String cell,
  required int day,
  required bool delivered,
  int step = 1,
}) {
  final out = [...gaps];
  final at = out.indexWhere((g) => g.cell == cell && g.day == day);
  final old = at < 0 ? GapDay(cell: cell, day: day) : out.removeAt(at);
  int moved(int n, bool this_) => this_ ? (n + step).clamp(0, 1 << 30) : n;
  final next = GapDay(
    cell: cell,
    day: day,
    delivered: moved(old.delivered, delivered),
    failed: moved(old.failed, !delivered),
  );
  if (next.delivered + next.failed > 0) out.add(next);
  if (out.length > gapEntriesMax) {
    out.sort((a, b) => a.day.compareTo(b.day));
    out.removeRange(0, out.length - gapEntriesMax);
  }
  return out;
}

/// How well messages get out of a hexagon.
enum GapLevel { unsure, good, patchy, bad }

/// Everything counted for one hexagon.
@immutable
final class GapCell {
  const GapCell(this.cell, this.delivered, this.failed);

  final String cell;
  final int delivered;
  final int failed;

  int get sends => delivered + failed;
  double get failRate => sends == 0 ? 0 : failed / sends;

  GapLevel get level => sends < gapMinSends
      ? GapLevel.unsure
      : failRate >= 0.5
      ? GapLevel.bad
      : failRate >= 0.2
      ? GapLevel.patchy
      : GapLevel.good;
}

/// [gaps] added up by hexagon.
List<GapCell> gapCells(List<GapDay> gaps) {
  final cells = <String, GapCell>{};
  for (final g in gaps) {
    final old = cells[g.cell];
    cells[g.cell] = GapCell(
      g.cell,
      (old?.delivered ?? 0) + g.delivered,
      (old?.failed ?? 0) + g.failed,
    );
  }
  return cells.values.toList();
}

/// The places messages fail most, worst first.
List<GapCell> worstGaps(List<GapCell> cells) =>
    ([
          for (final c in cells)
            if (c.sends >= gapMinSends && c.failed > 0) c,
        ]..sort((a, b) {
          final rate = b.failRate.compareTo(a.failRate);
          return rate != 0 ? rate : b.failed.compareTo(a.failed);
        }))
        .take(gapWorstMax)
        .toList();

/// The phone's last known position with its time, only if location is
/// already allowed; never asks and never turns GPS on. Tests replace this.
final gapLastKnownFixProvider = Provider<Future<CoverageFix?> Function()>(
  (ref) => () async {
    if (kIsWeb) return null;
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return null;
      }
      final p = await Geolocator.getLastKnownPosition();
      if (p == null) return null;
      return (
        latitude: p.latitude,
        longitude: p.longitude,
        accuracy: p.accuracy,
        time: p.timestamp,
      );
    } on Object {
      return null;
    }
  },
);

/// Where the person is now, for a message being sent: the phone's last known
/// position, then the hexagon recorder's, then the one the radio reports.
final gapPositionProvider = Provider<Future<LatLng?> Function()>(
  (ref) => () async {
    final now = ref.read(safetyClockProvider)().toUtc();
    LatLng? recent(CoverageFix? f) =>
        f == null || now.difference(f.time.toUtc()) >= gapFixMaxAge
        ? null
        : LatLng(f.latitude, f.longitude);
    final phone = recent(await ref.read(gapLastKnownFixProvider)());
    if (phone != null) return phone;
    if (!ref.mounted) return null;
    final recorder = recent(ref.read(coverageSharingProvider.notifier).lastFix);
    if (recorder != null) return recorder;
    return switch (ref.read(connectionProvider)) {
      Connected(:final radio) => switch ((
        radio.self.latitude,
        radio.self.longitude,
      )) {
        (final double lat, final double lon) when lat != 0 || lon != 0 =>
          LatLng(lat, lon),
        _ => null,
      },
      _ => null,
    };
  },
);

/// One message being followed until it is known whether it got through.
class _Sending {
  _Sending(this.cell);

  /// The hexagon it was sent from, or null if that can't be told.
  final Future<String?> cell;

  /// It failed, was delivered or went back to waiting. If it goes out again
  /// that is another try, maybe from somewhere else.
  bool over = false;

  /// How it was counted, once it was.
  bool? delivered;
  int? day;
}

/// Counts every direct message that is delivered or fails, for the hexagon
/// it was sent from. The place is noted when the message goes out, not when
/// the answer comes, as the person may have moved on by then.
final gapRecorderProvider = Provider<void>((ref) {
  final radioKey = ref.watch(radioKeyProvider);
  if (radioKey == null || radioKey.isEmpty || kIsWeb) return;
  final store = ref.watch(storeProvider);
  final clock = ref.read(safetyClockProvider);
  final sending = <int, _Sending>{};
  var first = true;
  // One change at a time, in the order they came.
  var work = Future<void>.value();

  Future<String?> cellNow() async {
    try {
      final at = await ref.read(gapPositionProvider)();
      if (at == null || !ref.mounted) return null;
      return ref.read(coverageCellOfProvider)(at.latitude, at.longitude);
    } on Object {
      return null;
    }
  }

  Future<void> count(_Sending m, bool delivered) async {
    final cell = await m.cell;
    if (cell == null || !ref.mounted) return;
    final before = m.delivered;
    if (before == delivered) return;
    final now = clock();
    final day = m.day ?? gapDay(now);
    await store.changeSetting(coverageGapsKey, (raw) {
      var gaps = readGaps(raw, now);
      if (before != null) {
        // It was counted as failed, and the answer came after all.
        gaps = countGap(
          gaps,
          cell: cell,
          day: day,
          delivered: before,
          step: -1,
        );
      }
      gaps = countGap(gaps, cell: cell, day: day, delivered: delivered);
      return jsonEncode([for (final g in gaps) g.toJson()]);
    });
    m
      ..delivered = delivered
      ..day = day;
  }

  void seen(List<Message> messages) {
    for (final m in messages) {
      if (m.textType != TextType.plain.value) continue;
      switch (m.status) {
        case MessageStatus.pending || MessageStatus.sent:
          // Sent again after failing counts as another message.
          if (sending[m.id]?.over ?? true) {
            sending[m.id] = _Sending(cellNow());
          }
        case MessageStatus.delivered || MessageStatus.failed:
          final delivered = m.status == MessageStatus.delivered;
          // One the radio never sent says nothing about the place.
          if (!delivered && m.attempts == 0) {
            sending[m.id]?.over = true;
            continue;
          }
          if (first) {
            // Settled before this started: counted then, if at all.
            sending[m.id] = _Sending(Future.value())
              ..over = true
              ..delivered = delivered;
            continue;
          }
          final one = sending[m.id] ??= _Sending(cellNow());
          one.over = true;
          if (one.delivered == delivered) continue;
          work = work.then((_) => count(one, delivered)).catchError((Object e) {
            if (ref.mounted) {
              ref.read(connectionLogProvider).add('coverage gaps: $e');
            }
          });
        case MessageStatus.waiting ||
            MessageStatus.held ||
            MessageStatus.received:
          // An answer to what already went out can still come.
          sending[m.id]?.over = true;
      }
    }
    first = false;
  }

  final since = clock().subtract(const Duration(days: 1));
  final sub = store
      .watchOutgoingDirectSince(radioKey, since.millisecondsSinceEpoch)
      .listen(
        seen,
        onError: (Object e) {
          ref.read(connectionLogProvider).add('coverage gaps: $e');
        },
      );
  ref.onDispose(sub.cancel);
});

/// The counts by hexagon. Empty under the cover.
final coverageGapsProvider = StreamProvider<List<GapCell>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(coverageGapsKey)
        .map(
          (rows) =>
              gapCells(readGaps(rows[''], ref.read(safetyClockProvider)())),
        ),
  ),
);

/// Forgets every count.
Future<void> clearCoverageGaps(MeshStore store) =>
    store.removeSetting(coverageGapsKey);
