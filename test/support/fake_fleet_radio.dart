import 'dart:async';

import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/radio/radio.dart';

/// A status block with the values the fleet page shows.
ServerStatus fleetStatusOf({
  int batteryMv = 4010,
  int noiseFloor = -112,
  double snr = 8.5,
  int upSeconds = 7200,
}) => ServerStatus(
  batteryMillivolts: batteryMv,
  txQueue: 0,
  noiseFloor: noiseFloor,
  lastRssi: -80,
  packetsReceived: 10,
  packetsSent: 5,
  airTimeSeconds: 30,
  upTimeSeconds: upSeconds,
  sentFlood: 1,
  sentDirect: 1,
  receivedFlood: 1,
  receivedDirect: 1,
  errorEvents: 0,
  lastSnr: snr,
  directDuplicates: 0,
  floodDuplicates: 0,
);

/// A made up mesh of repeaters that answer the way the test says.
class FakeFleetRadio implements FleetRadio {
  FakeFleetRadio({this.radioKey = 'radio'});

  @override
  final String radioKey;

  /// Keys the radio has as contacts.
  final known = <String>{};

  /// How logins go, by key; admin when not listed.
  final logins = <String, FleetLogin>{};

  /// Status by key; no answer when not listed.
  final statuses = <String, ServerStatus>{};

  /// Each repeater's settings, by key and then by name.
  final settings = <String, Map<String, String>>{};
  final firmware = <String, String>{};
  final neighbours = <String, int>{};

  /// Answers a command instead of the usual behaviour. Return
  /// [FakeFleetRadio.usual] to fall through.
  String? Function(String key, String command)? onCommand;
  static const usual = '\u0000usual';

  /// Everything asked, such as `login 01 secret` or `cmd 01 get af`, with
  /// the first two characters of the key.
  final log = <String>[];

  /// Passwords used, by key.
  final passwords = <String, String>{};

  /// Completes each call only when the test says so.
  Completer<void>? hold;

  final lateReplies = StreamController<FleetLateReply>.broadcast();

  @override
  Stream<FleetLateReply> get late => lateReplies.stream;

  String _short(String key) => key.substring(0, 2);

  @override
  Future<bool> knows(String key) async => known.contains(key);

  @override
  Future<FleetLogin> login(String key, String password) async {
    log.add('login ${_short(key)}');
    passwords[key] = password;
    await hold?.future;
    return logins[key] ?? FleetLogin.admin;
  }

  @override
  Future<ServerStatus?> status(String key) async {
    log.add('status ${_short(key)}');
    return statuses[key];
  }

  @override
  Future<int?> neighbourCount(String key) async {
    log.add('neighbours ${_short(key)}');
    return neighbours[key];
  }

  @override
  Future<String?> command(String key, String text) async {
    log.add('cmd ${_short(key)} $text');
    final custom = onCommand?.call(key, text);
    if (onCommand != null && custom != usual) return custom;
    final parts = text.split(' ');
    final mine = settings.putIfAbsent(key, () => {});
    return switch (parts) {
      ['ver'] => firmware[key],
      ['get', final name] => mine[name] == null ? null : '> ${mine[name]}',
      ['set', final name, final value] => () {
        mine[name] = value;
        return 'OK';
      }(),
      _ => null,
    };
  }
}

/// Passwords kept in memory.
class MemoryFleetSecrets implements FleetSecrets {
  final saved = <String, String>{};

  /// Whether saving works on this pretend device.
  bool works = true;

  @override
  Future<String?> read(String key) async => saved[key];

  @override
  Future<bool> write(String key, String password) async {
    if (works) saved[key] = password;
    return works;
  }

  @override
  Future<void> delete(String key) async => saved.remove(key);
}

/// Timers that run only when the test fires them.
class FakeTimers {
  final waiting = <_FakeTimer>[];

  /// Every wait that was asked for, in order.
  final asked = <Duration>[];

  /// Fire at once instead of waiting for [fire].
  bool instant = false;

  Timer start(Duration wait, void Function() done) {
    asked.add(wait);
    final timer = _FakeTimer(this, done);
    if (instant) {
      scheduleMicrotask(timer.fire);
    }
    waiting.add(timer);
    return timer;
  }

  /// Runs the oldest timer still waiting. False when there is none.
  bool fire() {
    if (waiting.isEmpty) return false;
    waiting.first.fire();
    return true;
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this._owner, this._done);

  final FakeTimers _owner;
  final void Function() _done;
  bool _active = true;

  void fire() {
    if (!_active) return;
    _active = false;
    _owner.waiting.remove(this);
    _done();
  }

  @override
  void cancel() {
    _active = false;
    _owner.waiting.remove(this);
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}
