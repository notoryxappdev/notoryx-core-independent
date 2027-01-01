/// Five pings to one repeater, one after another: how long each took, how
/// well each side heard the other, and how many were lost.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'auto_send.dart' show AutoSendHold, autoSendHold;
import 'connection.dart';
import 'cover_mode.dart';
import 'remote_busy.dart';
import 'safety.dart' show safetyClockProvider;

/// How many pings make a series.
const pingsInSeries = 5;

/// How long one ping may take before it counts as lost.
const pingLimit = Duration(seconds: 8);

/// How long after a series began the next one may start.
const pingRest = Duration(seconds: 30);

/// How many pings to a repeater's long address may be lost before its short
/// one is tried, for repeaters with older firmware.
const _longTries = 2;

/// One ping. The times and signals are null when it was lost.
final class PingTry {
  const PingTry({required this.hashBytes, this.took, this.there, this.here});

  /// How many bytes of the repeater's key it was sent to.
  final int hashBytes;
  final Duration? took;

  /// How well the repeater heard this radio, in dB.
  final double? there;

  /// How well this radio heard the answer, in dB.
  final double? here;

  bool get lost => took == null;
}

/// Why a series didn't start or ended early.
enum PingTrouble {
  /// A call for help is going on.
  sos,

  /// Something else is using the radio.
  busy,

  /// The radio could not send it, or went away.
  notSent,
}

/// What is known about the pings to one repeater.
final class PingSeriesState {
  const PingSeriesState({
    this.node,
    this.tries = const [],
    this.running = false,
    this.trouble,
    this.began,
  });

  /// The key of the repeater, in hex.
  final String? node;
  final List<PingTry> tries;
  final bool running;
  final PingTrouble? trouble;
  final DateTime? began;

  int get lost => tries.where((t) => t.lost).length;
  Iterable<Duration> get _times => tries.map((t) => t.took).nonNulls;

  /// Null when nothing came back.
  Duration? get average => _times.isEmpty
      ? null
      : _times.fold(Duration.zero, (sum, t) => sum + t) ~/ _times.length;
  Duration? get slowest =>
      _times.isEmpty ? null : _times.reduce((a, b) => a > b ? a : b);

  /// Whether the answers came to the one byte address only, which another
  /// repeater can have as well.
  bool get shortAddress => tries.any((t) => t.hashBytes == 1 && !t.lost);

  /// How long until another series may start at [now].
  Duration rest(DateTime now) {
    if (began == null) return Duration.zero;
    final gone = now.difference(began!).abs();
    return gone >= pingRest ? Duration.zero : pingRest - gone;
  }
}

/// A watch for timing a ping. Tests replace it.
final pingWatchProvider = Provider<Duration Function() Function()>(
  (ref) => () {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  },
);

final pingSeriesProvider = NotifierProvider<PingSeries, PingSeriesState>(
  PingSeries.new,
);

/// Runs one series at a time, whichever repeater it is for.
class PingSeries extends Notifier<PingSeriesState> {
  Completer<void>? _stop;

  @override
  PingSeriesState build() {
    // Raising the cover ends a series and forgets what it found.
    ref.watch(coverModeProvider);
    ref.onDispose(() {
      stop();
      _stop = null;
    });
    return const PingSeriesState();
  }

  /// Ends the series after what came in so far.
  void stop() {
    if (_stop case final c? when !c.isCompleted) c.complete();
  }

  /// Pings the repeater [node]. Does nothing while a series is running or
  /// the last one began a moment ago.
  Future<void> start(String node) async {
    final clock = ref.read(safetyClockProvider);
    if (state.running ||
        state.rest(clock()) > Duration.zero ||
        ref.read(coverModeProvider)) {
      return;
    }
    final stop = _stop = Completer<void>();
    var tries = const <PingTry>[];
    var began = state.began;
    void show({bool running = true, PingTrouble? trouble}) {
      // Not after a cover or another start took its place.
      if (!ref.mounted || !identical(_stop, stop)) return;
      state = PingSeriesState(
        node: node,
        tries: tries,
        running: running,
        trouble: trouble,
        began: began,
      );
    }

    show();
    final busy = ref.read(remoteBusyProvider.notifier);
    if (!busy.take(this)) {
      return show(running: false, trouble: PingTrouble.busy);
    }
    PingTrouble? trouble;
    try {
      final key = fromHex(node);
      var bytes = 4;
      var short = false;
      while (tries.length < pingsInSeries && !stop.isCompleted) {
        trouble = switch (await autoSendHold(ref)) {
          AutoSendHold.sos => PingTrouble.sos,
          AutoSendHold.busy => PingTrouble.busy,
          null => null,
        };
        if (trouble != null || stop.isCompleted) break;
        final connection = ref.read(connectionProvider);
        if (connection is! Connected) {
          trouble = PingTrouble.notSent;
          break;
        }
        if (tries.isEmpty) began = clock();
        show();
        final PingTry? one;
        try {
          one = await _ping(connection.sync, key, bytes, stop.future);
        } on RadioRequestException {
          // Older radios don't take the long address.
          if (bytes == 4 && tries.isEmpty) {
            bytes = 1;
            short = true;
            continue;
          }
          trouble = PingTrouble.notSent;
          break;
        }
        if (one == null) break; // stopped
        if (bytes == 1 && !short) {
          // This was to see whether only the short address works.
          short = true;
          if (!one.lost) {
            // The long one never could be answered, so it doesn't count.
            tries = [one];
          } else {
            bytes = 4;
            tries = [...tries, one];
          }
        } else {
          tries = [...tries, one];
          if (!short &&
              tries.length == _longTries &&
              tries.every((t) => t.lost)) {
            bytes = 1;
          }
        }
        show();
      }
    } finally {
      busy.release(this);
      show(running: false, trouble: trouble);
    }
  }

  /// Sends one ping. Null when [stopped] came first.
  Future<PingTry?> _ping(
    MeshSync sync,
    List<int> key,
    int bytes,
    Future<void> stopped,
  ) async {
    final elapsed = ref.read(pingWatchProvider)();
    final answer = sync
        .trace([key.sublist(0, bytes)], hashBytes: bytes)
        .timeout(pingLimit, onTimeout: () => null);
    answer.ignore();
    var gone = false;
    final reply = await Future.any([
      answer,
      stopped.then((_) {
        gone = true;
        return null;
      }),
    ]);
    if (reply == null || reply.snrs.isEmpty) {
      return gone ? null : PingTry(hashBytes: bytes);
    }
    return PingTry(
      hashBytes: bytes,
      took: elapsed(),
      there: reply.snrs.first,
      here: reply.finalSnr,
    );
  }
}
