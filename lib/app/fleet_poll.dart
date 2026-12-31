/// Polling the fleet: one repeater at a time, with a pause between them so
/// the mesh isn't kept busy, by hand or on a schedule.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'fleet.dart';
import 'fleet_radio.dart';
import 'remote_busy.dart';
import 'safety.dart';

/// The pause between two repeaters.
final fleetGapProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 20),
);

/// Firmware and neighbour counts are asked for again once this old.
const fleetFirmwareFresh = Duration(hours: 24);
const fleetNeighboursFresh = Duration(hours: 6);

/// Waits between repeaters, and ends a wait early when told to stop.
final class FleetPacer {
  FleetPacer(this._timer);

  final FleetTimer _timer;
  bool _stopped = false;
  Timer? _running;
  Completer<void>? _waiting;

  /// Whether [stop] was called since the last [reset].
  bool get stopped => _stopped;

  /// Makes the pacer usable for a new run.
  void reset() => _stopped = false;

  /// Asks the run to end. A pause ends now; work already on the air
  /// finishes first.
  void stop() {
    _stopped = true;
    _running?.cancel();
    final waiting = _waiting;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  /// Completes after [gap], or at once when stopped.
  Future<void> wait(Duration gap) {
    if (_stopped) return Future.value();
    final waiting = _waiting = Completer<void>();
    _running = _timer(gap, () {
      if (!waiting.isCompleted) waiting.complete();
    });
    return waiting.future;
  }
}

/// Does [work] for each of [items] in order, pausing [gap] between two,
/// until done or [pacer] is stopped. Returns how many were done.
Future<int> runPaced<T>(
  List<T> items,
  FleetPacer pacer,
  Duration gap,
  Future<void> Function(T item) work,
) async {
  var done = 0;
  for (final item in items) {
    if (pacer.stopped) break;
    if (done > 0) {
      await pacer.wait(gap);
      if (pacer.stopped) break;
    }
    await work(item);
    done++;
  }
  return done;
}

/// Asks one repeater how it is and keeps the answer.
final class FleetPoller {
  FleetPoller({
    required this._radio,
    required this._store,
    required this._secrets,
    required this._clock,
  });

  final FleetRadio _radio;
  final FleetStore _store;
  final FleetSecrets _secrets;
  final DateTime Function() _clock;

  /// Logs in to [repeater], asks for its status, and for its firmware and
  /// neighbour count when what is stored has gone stale. Stores and
  /// returns the result; a failure keeps the older readings.
  Future<FleetHealth> poll(
    FleetRepeater repeater, {
    required int fleetSize,
  }) async {
    final was = repeater.health;
    FleetHealth failed(FleetFailure why) => FleetHealth(
      polledAt: _clock(),
      answeredAt: was.answeredAt,
      batteryMv: was.batteryMv,
      noiseFloor: was.noiseFloor,
      snr: was.snr,
      upSeconds: was.upSeconds,
      firmware: was.firmware,
      firmwareAt: was.firmwareAt,
      neighbours: was.neighbours,
      neighboursAt: was.neighboursAt,
      failure: why,
    );

    FleetHealth health;
    try {
      health = await _ask(repeater, failed);
    } on Object {
      health = failed(FleetFailure.other);
    }
    await _store.saveHealth(repeater.key, health);
    final at = health.answeredAt;
    if (health.failure == null && at != null) {
      await _store.addPoint(repeater.key, (
        at: at,
        batteryMv: health.batteryMv ?? 0,
        noiseFloor: health.noiseFloor ?? 0,
      ), fleetSize: fleetSize);
    }
    return health;
  }

  Future<FleetHealth> _ask(
    FleetRepeater repeater,
    FleetHealth Function(FleetFailure why) failed,
  ) async {
    final key = repeater.key;
    final was = repeater.health;
    if (!await _radio.knows(key)) return failed(FleetFailure.notInContacts);
    final password = await _secrets.read(key) ?? '';
    switch (await _radio.login(key, password)) {
      case FleetLogin.refused:
        return failed(FleetFailure.loginRefused);
      case FleetLogin.noAnswer:
        return failed(FleetFailure.noAnswer);
      case FleetLogin.admin || FleetLogin.guest:
    }
    final status = await _radio.status(key);
    if (status == null) return failed(FleetFailure.noAnswer);
    final now = _clock();
    bool stale(DateTime? at, Duration fresh) =>
        // A time still to come was written while the clock was wrong.
        at == null || at.isAfter(now) || now.difference(at) > fresh;

    var firmware = was.firmware;
    var firmwareAt = was.firmwareAt;
    if (firmware == null || stale(firmwareAt, fleetFirmwareFresh)) {
      final reply = cleanFirmware(await _radio.command(key, 'ver'));
      if (reply != null) {
        firmware = reply;
        firmwareAt = _clock();
      }
    }
    var neighbours = was.neighbours;
    var neighboursAt = was.neighboursAt;
    if (neighbours == null || stale(neighboursAt, fleetNeighboursFresh)) {
      final count = await _radio.neighbourCount(key);
      if (count != null) {
        neighbours = count;
        neighboursAt = _clock();
      }
    }
    return FleetHealth(
      polledAt: now,
      answeredAt: now,
      batteryMv: status.batteryMillivolts,
      noiseFloor: status.noiseFloor,
      snr: status.lastSnr,
      upSeconds: status.upTimeSeconds,
      firmware: firmware,
      firmwareAt: firmwareAt,
      neighbours: neighbours,
      neighboursAt: neighboursAt,
    );
  }
}

/// The repeater's answer to `ver` as one short line, or null when [reply]
/// is missing or empty.
String? cleanFirmware(String? reply) {
  if (reply == null) return null;
  final line = reply
      .replaceFirst(RegExp(r'^\s*-?>\s*'), '')
      .split('\n')
      .first
      .trim();
  if (line.isEmpty) return null;
  return line.length > 60 ? line.substring(0, 60) : line;
}

/// How a run of polls is going.
final class FleetPollState {
  const FleetPollState({
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.current,
    this.stopping = false,
  });

  final bool running;

  /// Repeaters finished, of [total].
  final int done;
  final int total;

  /// The key of the repeater being asked now.
  final String? current;

  /// Stop was asked for; the run ends after [current].
  final bool stopping;
}

final fleetPollProvider = NotifierProvider<FleetPolling, FleetPollState>(
  FleetPolling.new,
);

/// Runs polls, one run at a time.
class FleetPolling extends Notifier<FleetPollState> {
  FleetPacer? _pacer;

  @override
  FleetPollState build() => const FleetPollState();

  /// Polls every repeater on the list, or only [only]. False when a run is
  /// already going, something else is asking through the radio, or no radio
  /// is connected. Ends early when the radio goes away: the repeaters after
  /// that weren't asked, so nothing is held against them.
  Future<bool> pollAll({String? only}) async {
    final radioKey = ref.read(fleetRadioProvider)?.radioKey;
    if (state.running || radioKey == null) return false;
    final busy = ref.read(remoteBusyProvider.notifier);
    final hold = Object();
    if (!busy.take(hold)) return false;
    try {
      return await _run(radioKey, only);
    } finally {
      busy.release(hold);
    }
  }

  Future<bool> _run(String radioKey, String? only) async {
    final store = ref.read(fleetStoreProvider);
    final all = await store.load();
    final targets = [
      for (final r in all)
        if (only == null || r.key == only) r,
    ];
    if (targets.isEmpty || !ref.mounted) return false;
    final pacer = _pacer = FleetPacer(ref.read(fleetTimerProvider));
    state = FleetPollState(running: true, total: targets.length);
    var done = 0;
    try {
      await runPaced(targets, pacer, ref.read(fleetGapProvider), (r) async {
        if (!ref.mounted) return;
        // Looked up each time: after a short drop there is a new one.
        final radio = ref.read(fleetRadioProvider);
        if (radio == null || radio.radioKey != radioKey) {
          pacer.stop();
          return;
        }
        final poller = FleetPoller(
          radio: radio,
          store: store,
          secrets: ref.read(fleetSecretsProvider),
          clock: ref.read(safetyClockProvider),
        );
        state = FleetPollState(
          running: true,
          done: done,
          total: targets.length,
          current: r.key,
          stopping: pacer.stopped,
        );
        // Read again: an earlier poll in this run may have changed it.
        final fresh = (await store.load()).where((x) => x.key == r.key);
        if (fresh.isEmpty) return;
        await poller.poll(fresh.first, fleetSize: all.length);
        done++;
        if (!ref.mounted) return;
        state = FleetPollState(
          running: true,
          done: done,
          total: targets.length,
          stopping: pacer.stopped,
        );
      });
    } finally {
      if (ref.mounted) {
        state = FleetPollState(done: done, total: targets.length);
      }
    }
    return true;
  }

  /// Ends the run once the repeater being asked has answered or not.
  void stop() {
    if (!state.running) return;
    _pacer?.stop();
    state = FleetPollState(
      running: true,
      done: state.done,
      total: state.total,
      current: state.current,
      stopping: true,
    );
  }
}

/// The hours between scheduled polls that can be chosen; 0 is off.
const fleetScheduleChoices = [0, 1, 3, 6, 12, 24];

const _everySetting = 'fleet_v1:every';
const _lastRunSetting = 'fleet_v1:last_run';

final fleetScheduleProvider = AsyncNotifierProvider<FleetSchedule, int>(
  FleetSchedule.new,
);

/// How often the whole list is polled by itself, in hours; 0 for never.
class FleetSchedule extends AsyncNotifier<int> {
  @override
  Future<int> build() async {
    final stored = int.tryParse(
      await ref.read(storeProvider).setting(_everySetting) ?? '',
    );
    return fleetScheduleChoices.contains(stored) ? stored! : 0;
  }

  Future<void> set(int hours) async {
    if (!fleetScheduleChoices.contains(hours)) return;
    final store = ref.read(storeProvider);
    if (hours == 0) {
      await store.removeSetting(_everySetting);
    } else {
      await store.saveSetting(_everySetting, '$hours');
      // Count from now, so turning it on doesn't start a run right away.
      await store.saveSetting(
        _lastRunSetting,
        '${ref.read(safetyClockProvider)().millisecondsSinceEpoch}',
      );
    }
    state = AsyncData(hours);
  }
}

/// Calls back again and again, to see whether a scheduled poll is due.
/// Tests replace it.
typedef FleetTicker = Timer Function(void Function() tick);

final fleetTickerProvider = Provider<FleetTicker>(
  (ref) =>
      (tick) => Timer.periodic(const Duration(minutes: 1), (_) => tick()),
);

/// Polls the list on the chosen schedule while the app is running and a
/// radio is connected.
final fleetSchedulerProvider = Provider<void>((ref) {
  final hours = ref.watch(fleetScheduleProvider).value ?? 0;
  final connected = ref.watch(fleetRadioProvider) != null;
  if (hours == 0 || !connected) return;
  var busy = false;
  Future<void> check() async {
    if (busy || ref.read(fleetPollProvider).running) return;
    // Something else is asking: look again at the next tick.
    if (ref.read(remoteBusyProvider)) return;
    busy = true;
    try {
      final store = ref.read(storeProvider);
      final now = ref.read(safetyClockProvider)();
      final last = int.tryParse(await store.setting(_lastRunSetting) ?? '');
      // A last run that is still to come was noted while the clock was
      // wrong, and must not hold up the next one.
      final since = last == null ? -1 : now.millisecondsSinceEpoch - last;
      if (since >= 0 && since < Duration(hours: hours).inMilliseconds) return;
      await store.saveSetting(_lastRunSetting, '${now.millisecondsSinceEpoch}');
      if (!ref.mounted) return;
      final started = await ref.read(fleetPollProvider.notifier).pollAll();
      if (started) return;
      // Something else got in first. It is still due.
      await (last == null
          ? store.removeSetting(_lastRunSetting)
          : store.saveSetting(_lastRunSetting, '$last'));
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('fleet poll: $e');
    } finally {
      busy = false;
    }
  }

  final timer = ref.read(fleetTickerProvider)(() => unawaited(check()));
  ref.onDispose(timer.cancel);
});
