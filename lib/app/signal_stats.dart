/// How strong the packets a radio hears are: lowest, average, highest and
/// spread. Counted from the moment a radio connects and started again for
/// the next connection, so two radios are never mixed. Nothing is saved.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'csv.dart';
import 'safety.dart' show safetyClockProvider;

/// The count, lowest, highest, average and spread of some readings. Kept as
/// running sums, so it takes the same room for ten readings as for a
/// million.
final class Spread {
  const Spread._(this.count, this.low, this.high, this.mean, this._squares);

  static const none = Spread._(0, 0, 0, 0, 0);

  factory Spread.of(Iterable<double> values) =>
      values.fold(none, (sum, v) => sum.add(v));

  final int count;
  final double low;
  final double high;

  /// The plain average of the readings in dB.
  final double mean;
  final double _squares;

  /// The standard deviation: about two thirds of the readings lie within
  /// this much of the average.
  double get deviation => count < 2 ? 0 : math.sqrt(_squares / count);

  Spread add(double v) => and(Spread._(1, v, v, v, 0));

  /// Both together, as if counted in one go.
  Spread and(Spread other) {
    if (count == 0) return other;
    if (other.count == 0) return this;
    final n = count + other.count;
    final apart = other.mean - mean;
    return Spread._(
      n,
      math.min(low, other.low),
      math.max(high, other.high),
      mean + apart * other.count / n,
      _squares + other._squares + apart * apart * count * other.count / n,
    );
  }
}

/// The packets heard in one minute.
typedef SignalMinute = ({DateTime start, Spread rssi, Spread snr});

/// Minutes kept, the newest last: a day.
const signalMinutesKept = 24 * 60;

/// What was heard on one connection.
final class SignalStats {
  const SignalStats({
    this.radioKey,
    this.since,
    this.minutes = const [],
    this.rssi = Spread.none,
    this.snr = Spread.none,
  });

  /// The radio this is about, and when counting began. Null before one
  /// connected.
  final String? radioKey;
  final DateTime? since;

  final List<SignalMinute> minutes;

  /// Everything since [since], also what is older than [minutes].
  final Spread rssi;
  final Spread snr;

  int get packets => rssi.count;

  /// The figures for the last [span] before [now], to the minute, or for
  /// the whole connection without one.
  ({Spread rssi, Spread snr, List<SignalMinute> minutes}) within(
    Duration? span,
    DateTime now,
  ) {
    if (span == null) return (rssi: rssi, snr: snr, minutes: minutes);
    final from = now.subtract(span);
    final kept = [
      for (final m in minutes)
        if (m.start.add(const Duration(minutes: 1)).isAfter(from)) m,
    ];
    return (
      rssi: kept.fold(Spread.none, (sum, m) => sum.and(m.rssi)),
      snr: kept.fold(Spread.none, (sum, m) => sum.and(m.snr)),
      minutes: kept,
    );
  }

  SignalStats _heard(DateTime at, double rssiDbm, double snrDb) {
    final start = DateTime(at.year, at.month, at.day, at.hour, at.minute);
    // After the clock was set back, minutes still to come can't be right.
    // The packets in them stay in the count of the whole connection.
    final ahead = start.add(const Duration(minutes: 2));
    final minutes =
        this.minutes.isEmpty || this.minutes.last.start.isBefore(ahead)
        ? this.minutes
        : [
            for (final m in this.minutes)
              if (!m.start.isAfter(start)) m,
          ];
    final last = minutes.lastOrNull;
    // A clock that went back a little counts towards the newest minute.
    final same = last != null && !start.isAfter(last.start);
    final minute = (
      start: same ? last.start : start,
      rssi: (same ? last.rssi : Spread.none).add(rssiDbm),
      snr: (same ? last.snr : Spread.none).add(snrDb),
    );
    final next = [...same ? minutes.take(minutes.length - 1) : minutes, minute];
    return SignalStats(
      radioKey: radioKey,
      since: since,
      minutes: next.length > signalMinutesKept
          ? next.sublist(next.length - signalMinutesKept)
          : next,
      rssi: rssi.add(rssiDbm),
      snr: snr.add(snrDb),
    );
  }
}

/// How often the figures on screen may change.
const signalStatsPace = Duration(milliseconds: 500);

/// Counts for the connected radio, or the last one after it went.
final signalStatsProvider = NotifierProvider<SignalStatsNotifier, SignalStats>(
  SignalStatsNotifier.new,
);

class SignalStatsNotifier extends Notifier<SignalStats> {
  StreamSubscription<RxLog>? _sub;
  Timer? _show;

  /// Ahead of [state] for up to [signalStatsPace].
  SignalStats _now = const SignalStats();

  @override
  SignalStats build() {
    ref.listen(
      connectionProvider.select(
        (s) => s is Connected ? (key: s.radio.key, sync: s.sync) : null,
      ),
      (_, next) {
        unawaited(_sub?.cancel());
        _sub = null;
        if (next == null) return;
        _begin(next.key);
        _sub = next.sync.heard.listen(add);
      },
      fireImmediately: true,
    );
    ref.onDispose(() {
      _sub?.cancel();
      _show?.cancel();
    });
    return _now;
  }

  void _begin(String radioKey) {
    _now = SignalStats(
      radioKey: radioKey,
      since: ref.read(safetyClockProvider)(),
    );
    _publish();
  }

  void _publish() {
    _show?.cancel();
    _show = null;
    // During build the first state is what build returns.
    if (stateOrNull != null) state = _now;
  }

  /// Counts one packet, heard now.
  void add(RxLog log) {
    _now = _now._heard(
      ref.read(safetyClockProvider)(),
      log.rssi.toDouble(),
      log.snr,
    );
    _show ??= Timer(signalStatsPace, _publish);
  }

  /// Starts counting again.
  void clear() {
    if (_now.radioKey case final key?) _begin(key);
  }
}

/// [signalStatsProvider] for screens: nothing while the cover is up.
final shownSignalStatsProvider = Provider<SignalStats>(
  (ref) => ref.watch(coverModeProvider)
      ? const SignalStats()
      : ref.watch(signalStatsProvider),
);

/// [minutes] as a CSV file, one line for each minute with packets in it.
String signalCsv(List<SignalMinute> minutes) {
  final out = StringBuffer(
    'time,packets,rssi_low_dbm,rssi_average_dbm,rssi_high_dbm,rssi_spread_db,'
    'snr_low_db,snr_average_db,snr_high_db,snr_spread_db\r\n',
  );
  String one(double v) => v.toStringAsFixed(1);
  for (final (:start, :rssi, :snr) in minutes) {
    // Plain numbers, so a spreadsheet can add them up. Nothing here comes
    // from another person.
    out.write(
      '${csvCell(start.toUtc().toIso8601String())},${rssi.count},'
      '${one(rssi.low)},${one(rssi.mean)},${one(rssi.high)},'
      '${one(rssi.deviation)},'
      '${one(snr.low)},${one(snr.mean)},${one(snr.high)},'
      '${one(snr.deviation)}\r\n',
    );
  }
  return out.toString();
}
