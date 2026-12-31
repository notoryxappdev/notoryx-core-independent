/// Live sensor updates: a sensor is asked to send a reading by itself when
/// it moves by more than a threshold, for a set time.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'language.dart';
import 'notifications.dart';
import 'safety.dart' show safetyClockProvider;
import 'zone_alerts.dart' show alertStrings;

// The wire format

/// First byte of the request that starts live updates, and of the one that
/// ends them.
const liveSubscribeType = 8;
const liveUnsubscribeType = 9;

/// The thresholds of one request may take this many bytes.
const liveThresholdBudget = 14;

/// How long live updates can last, in hours.
const liveHourChoices = [1, 6, 18];

/// One reading to watch: the sensor sends when it moves by more than
/// [step].
final class LiveThreshold {
  const LiveThreshold(this.channel, this.kind, this.step);

  final int channel;
  final LppKind kind;

  /// In the reading's own unit, e.g. 0.5 for half a degree.
  final double step;

  /// Bytes this takes in a request: channel, type and the value.
  int get size => 2 + kind.width;

  /// The step as the sensor counts it, at least 1.
  int get raw {
    final most = kind.width == 1 ? 0xFF : 0xFFFF;
    return (step * kind.divisor).round().clamp(1, most);
  }

  @override
  bool operator ==(Object other) =>
      other is LiveThreshold &&
      other.channel == channel &&
      other.kind == kind &&
      other.step == step;

  @override
  int get hashCode => Object.hash(channel, kind, step);

  @override
  String toString() => 'LiveThreshold($channel, ${kind.name}, $step)';
}

/// Whether a reading of [kind] can be watched: one value of one or two
/// bytes.
bool liveWatchable(LppKind kind) => kind.count == 1 && kind.width <= 2;

/// The step a reading of [kind] starts with.
double defaultLiveStep(LppKind kind) => switch (kind) {
  LppKind.temperature => 0.5,
  LppKind.humidity => 2,
  LppKind.barometer => 1,
  LppKind.voltage => 0.1,
  LppKind.current => 0.05,
  LppKind.luminosity => 50,
  LppKind.concentration => 50,
  LppKind.percentage => 5,
  LppKind.analogInput || LppKind.analogOutput => 0.1,
  LppKind.altitude => 10,
  _ => 1,
};

/// Bytes [thresholds] take together.
int liveThresholdBytes(Iterable<LiveThreshold> thresholds) =>
    thresholds.fold(0, (sum, t) => sum + t.size);

/// The request that starts live updates for [seconds]. [tag] (32 bits)
/// comes back at the start of every update. Throws [ArgumentError] when the
/// thresholds take more than [liveThresholdBudget] bytes, a reading can't
/// be watched, or [seconds] doesn't fit in two bytes.
Uint8List liveSubscribeRequest({
  required int tag,
  required int seconds,
  required List<LiveThreshold> thresholds,
}) {
  if (seconds < 1 || seconds > 0xFFFF) {
    throw ArgumentError.value(seconds, 'seconds');
  }
  final length = liveThresholdBytes(thresholds);
  if (thresholds.isEmpty || length > liveThresholdBudget) {
    throw ArgumentError.value(length, 'thresholds', 'must be 1 to 14 bytes');
  }
  final out = BytesBuilder()
    ..addByte(liveSubscribeType)
    ..add([
      tag & 0xFF,
      (tag >> 8) & 0xFF,
      (tag >> 16) & 0xFF,
      tag >>> 24 & 0xFF,
    ])
    ..add([seconds & 0xFF, seconds >> 8])
    ..addByte(0)
    ..addByte(length);
  for (final t in thresholds) {
    if (!liveWatchable(t.kind)) {
      throw ArgumentError.value(t.kind, 'thresholds', 'cannot be watched');
    }
    final raw = t.raw;
    out
      ..addByte(t.channel & 0xFF)
      ..addByte(t.kind.value);
    if (t.kind.width == 2) out.addByte(raw >> 8);
    out.addByte(raw & 0xFF);
  }
  return out.toBytes();
}

/// The request that ends live updates.
Uint8List liveUnsubscribeRequest() =>
    Uint8List.fromList(const [liveUnsubscribeType]);

/// A sensor's answer to [liveSubscribeRequest].
typedef LiveGrant = ({int seconds, String region});

/// Reads the answer: the seconds granted (0 means refused), two bytes that
/// are skipped, then the name of the region updates are sent in. Null when
/// [data] is too short to be one.
LiveGrant? parseLiveGrant(List<int> data) {
  if (data.length < 2) return null;
  final region = data.length > 4
      ? utf8.decode(_untilZero(data.sublist(4)), allowMalformed: true).trim()
      : '';
  return (seconds: data[0] | (data[1] << 8), region: region);
}

List<int> _untilZero(List<int> bytes) {
  final end = bytes.indexOf(0);
  return end < 0 ? bytes : bytes.sublist(0, end);
}

/// One update a sensor sent by itself.
typedef LiveUpdate = ({
  /// The sensor's own clock, Unix seconds.
  int sensorTime,
  List<LppReading> readings,

  /// The readings as they arrived, for the telemetry history.
  List<int> lpp,
});

/// Reads what follows the tag of an update: the sensor's clock, then the
/// readings. A reading cut short is dropped and the ones before it kept.
/// Null when even the clock is cut short.
LiveUpdate? parseLiveUpdate(List<int> data) {
  if (data.length < 4) return null;
  final time = data[0] | (data[1] << 8) | (data[2] << 16) | (data[3] << 24);
  final lpp = data.sublist(4);
  return (sensorTime: time, readings: decodeLpp(lpp), lpp: lpp);
}

// The session

/// Why live updates did not start.
enum LiveProblem { notConnected, couldNotSend, noAnswer, refused }

/// One update as the phone saw it.
typedef LiveSeen = ({DateTime at, List<LppReading> readings});

/// What the live card shows for one sensor.
final class LiveSensorState {
  const LiveSensorState({
    this.starting = false,
    this.problem,
    this.watched = const [],
    this.until,
    this.region = '',
    this.count = 0,
    this.updates = const [],
    this.latest = const [],
    this.endsSoon = false,
    this.stopUnconfirmed = false,
    this.ended = false,
  });

  /// Waiting for the sensor to answer.
  final bool starting;
  final LiveProblem? problem;

  /// What the sensor was asked to watch.
  final List<LiveThreshold> watched;

  /// When the updates end. Null while none are running.
  final DateTime? until;

  /// The region the sensor sends its updates in.
  final String region;

  /// Updates received since the start.
  final int count;

  /// The newest updates, oldest first, at most [liveUpdatesKept].
  final List<LiveSeen> updates;

  /// The newest value of each reading seen so far.
  final List<LppReading> latest;

  /// Five minutes or less are left.
  final bool endsSoon;

  /// Stopped on the phone, but the sensor didn't confirm.
  final bool stopUnconfirmed;

  /// The time ran out.
  final bool ended;

  bool get active => until != null;

  DateTime? get lastUpdateAt => updates.isEmpty ? null : updates.last.at;
}

/// Updates kept in memory per sensor.
const liveUpdatesKept = 50;

/// How long the sensor gets to answer a start or stop request.
final liveAnswerWaitProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 30),
);

/// How long before the end the "ends soon" notice comes.
final liveNoticeBeforeProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 5),
);

/// Makes the 32-bit tag of a new subscription. Tests replace it.
final liveTagProvider = Provider<int Function()>((ref) {
  final random = math.Random();
  return () => random.nextInt(0x7FFFFFFF) + 1;
});

/// Live updates from one sensor, by its key (hex). They keep running while
/// the app does, also when the page is left.
final liveSensorProvider =
    NotifierProvider.family<LiveSensor, LiveSensorState, String>(
      LiveSensor.new,
    );

class LiveSensor extends Notifier<LiveSensorState> {
  LiveSensor(this.nodeKey);

  /// The sensor's public key, hex.
  final String nodeKey;

  StreamSubscription<BinaryResponse>? _updates;
  Timer? _endTimer;
  Timer? _noticeTimer;
  int? _tag;
  int _hours = 1;

  /// Goes up when the person stops, so an answer to what was asked before
  /// that no longer counts.
  int _turn = 0;
  String _name = '';

  DateTime _now() => ref.read(safetyClockProvider)();

  @override
  LiveSensorState build() {
    ref.onDispose(_drop);
    // After a reconnect the updates come through the new connection.
    ref.listen(connectionProvider, (_, next) {
      if (state.active && next is Connected) _listen(next.sync);
    });
    return const LiveSensorState();
  }

  void _drop() {
    unawaited(_updates?.cancel());
    _updates = null;
    _endTimer?.cancel();
    _noticeTimer?.cancel();
    _endTimer = _noticeTimer = null;
    _tag = null;
  }

  void _listen(MeshSync sync) {
    unawaited(_updates?.cancel());
    _updates = sync.nodes.tagged.listen((push) {
      if (push.tag != _tag) return;
      final update = parseLiveUpdate(push.data);
      if (update != null) _take(sync, update);
    });
  }

  void _take(MeshSync sync, LiveUpdate update) {
    if (!state.active) return;
    final seen = (at: _now(), readings: update.readings);
    final all = [...state.updates, seen];
    final latest = [...state.latest];
    for (final r in update.readings) {
      final i = latest.indexWhere(
        (l) => l.channel == r.channel && l.kind == r.kind,
      );
      if (i < 0) {
        latest.add(r);
      } else {
        latest[i] = r;
      }
    }
    state = LiveSensorState(
      starting: state.starting,
      watched: state.watched,
      until: state.until,
      region: state.region,
      count: state.count + 1,
      updates: all.length > liveUpdatesKept
          ? all.sublist(all.length - liveUpdatesKept)
          : all,
      latest: latest,
      endsSoon: state.endsSoon,
    );
    final radioKey = sync.radio?.key;
    if (radioKey != null && update.readings.isNotEmpty) {
      // Into the history too, so the charts and limits see it.
      unawaited(
        ref
            .read(storeProvider)
            .saveTelemetry(radioKey, nodeKey, update.lpp)
            .catchError((Object _) {}),
      );
    }
  }

  /// Asks the sensor to send [thresholds] by itself for [hours]. [name] is
  /// the sensor's name, for the notice before the end.
  Future<void> start({
    required List<LiveThreshold> thresholds,
    required int hours,
    required String name,
  }) async {
    if (state.starting) return;
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) {
      state = _with(problem: LiveProblem.notConnected);
      return;
    }
    final tag = ref.read(liveTagProvider)();
    final request = liveSubscribeRequest(
      tag: tag,
      seconds: hours * 3600,
      thresholds: thresholds,
    );
    final turn = _turn;
    state = _with(starting: true);
    LiveProblem? problem;
    LiveGrant? grant;
    try {
      final answer = await connection.sync.nodes
          .request(PublicKey.fromHex(nodeKey), request)
          .timeout(ref.read(liveAnswerWaitProvider), onTimeout: () => null);
      grant = answer == null ? null : parseLiveGrant(answer);
      if (grant == null) {
        problem = LiveProblem.noAnswer;
      } else if (grant.seconds == 0) {
        problem = LiveProblem.refused;
      }
    } on RadioRequestException {
      problem = LiveProblem.couldNotSend;
    }
    if (!ref.mounted || turn != _turn) return;
    if (problem != null || grant == null) {
      // What is running, if anything, runs on. It may have ended meanwhile.
      state = _with(starting: false, problem: problem);
      return;
    }
    _drop();
    _tag = tag;
    _hours = hours;
    _name = name;
    final length = Duration(seconds: grant.seconds);
    final until = _now().add(length);
    state = LiveSensorState(
      watched: thresholds,
      until: until,
      region: grant.region,
      count: state.count,
      updates: state.updates,
      latest: state.latest,
    );
    _listen(connection.sync);
    _endTimer = Timer(length, _end);
    final notice = length - ref.read(liveNoticeBeforeProvider);
    if (notice > Duration.zero) {
      _noticeTimer = Timer(notice, _warn);
    } else {
      state = _with(endsSoon: true);
    }
  }

  /// The state as it is, without an old problem and with what is given.
  LiveSensorState _with({
    bool? starting,
    bool? endsSoon,
    LiveProblem? problem,
  }) => LiveSensorState(
    starting: starting ?? state.starting,
    problem: problem,
    watched: state.watched,
    until: state.until,
    region: state.region,
    count: state.count,
    updates: state.updates,
    latest: state.latest,
    endsSoon: endsSoon ?? state.endsSoon,
    ended: state.ended && !(starting ?? state.starting),
  );

  void _warn() {
    if (!state.active) return;
    state = _with(endsSoon: true);
    final l10n = alertStrings(ref.read(languageProvider).value);
    final connection = ref.read(connectionProvider);
    unawaited(
      ref
          .read(messageNotifierProvider)
          .show(
            id: '$nodeKey|live-ends'.hashCode & 0x7fffffff,
            title: l10n.liveEndsSoonTitle,
            body: l10n.liveEndsSoonBody(_name),
            chat: (
              thread: Threads.direct(nodeKey),
              title: _name,
              isChannel: false,
            ),
            kind: AlertKind.places,
            radioKey: connection is Connected ? connection.radio.key : null,
          ),
    );
  }

  void _end() {
    final before = state;
    _drop();
    state = LiveSensorState(
      // An answer to "Extend" may still come and start them again.
      starting: before.starting,
      count: before.count,
      updates: before.updates,
      latest: before.latest,
      ended: true,
    );
  }

  /// Asks again with the same readings and time, before the updates end.
  Future<void> extend() async {
    if (!state.active) return;
    await start(thresholds: state.watched, hours: _hours, name: _name);
  }

  /// Ends the updates on the phone at once, then tells the sensor. When it
  /// doesn't confirm, the updates stop there when the time runs out.
  Future<void> stop() async {
    if (!state.active) return;
    final before = state;
    _turn++;
    _drop();
    state = LiveSensorState(
      count: before.count,
      updates: before.updates,
      latest: before.latest,
    );
    var confirmed = false;
    final connection = ref.read(connectionProvider);
    if (connection is Connected) {
      try {
        confirmed =
            await connection.sync.nodes
                .request(PublicKey.fromHex(nodeKey), liveUnsubscribeRequest())
                .timeout(
                  ref.read(liveAnswerWaitProvider),
                  onTimeout: () => null,
                ) !=
            null;
      } on RadioRequestException {
        confirmed = false;
      }
    }
    if (!ref.mounted || confirmed || state.active || state.starting) return;
    state = LiveSensorState(
      count: state.count,
      updates: state.updates,
      latest: state.latest,
      stopUnconfirmed: true,
    );
  }
}

// Asking again and again

/// How often and how many times the telemetry page asks by itself.
typedef AutoRefreshSettings = ({int seconds, int times});

const autoRefreshDefault = (seconds: 20, times: 10);

String _autoKey(String radioKey, String nodeKey) =>
    'telemetry_auto_v1:$radioKey:$nodeKey';

/// The auto refresh choices remembered for a contact.
Future<AutoRefreshSettings> loadAutoRefresh(
  MeshStore store,
  String radioKey,
  String nodeKey,
) async {
  final raw = await store.setting(_autoKey(radioKey, nodeKey));
  if (raw == null) return autoRefreshDefault;
  try {
    final m = jsonDecode(raw);
    if (m is! Map) return autoRefreshDefault;
    final seconds = m['seconds'], times = m['times'];
    return (
      seconds: seconds is int ? seconds.clamp(10, 300) : 20,
      times: times is int ? times.clamp(1, 10) : 10,
    );
  } on FormatException {
    return autoRefreshDefault;
  }
}

Future<void> saveAutoRefresh(
  MeshStore store,
  String radioKey,
  String nodeKey,
  AutoRefreshSettings settings,
) => store.saveSetting(
  _autoKey(radioKey, nodeKey),
  jsonEncode({'seconds': settings.seconds, 'times': settings.times}),
);

/// How long one second of the auto refresh wait takes. Tests shorten it.
final autoRefreshSecondProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 1),
);
