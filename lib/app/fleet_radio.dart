/// How the fleet tools talk to repeaters: log in, ask for status, and send
/// a console command and wait for its answer.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/data.dart';
import '../radio/protocol/airtime.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'repeater_report.dart' show noteRepeaterChecked;
import 'safety.dart';
import 'server_history.dart' show keepServerCheck;

/// How a login went.
enum FleetLogin { admin, guest, refused, noAnswer }

/// An answer that came after its command was given up on.
typedef FleetLateReply = ({String key, String command, String reply});

/// What the fleet tools need from a radio. Keys are 64 hex characters.
/// Methods throw when the radio itself can't send.
abstract interface class FleetRadio {
  /// The key of the radio in hand, to notice when another one takes over.
  String get radioKey;

  /// Whether the radio has [key] in its contacts; it can't reach others.
  Future<bool> knows(String key);

  Future<FleetLogin> login(String key, String password);

  /// The repeater's status, or null when it doesn't answer.
  Future<ServerStatus?> status(String key);

  /// How many nodes the repeater hears directly, or null with no answer.
  Future<int?> neighbourCount(String key);

  /// Sends a console command and returns the answer, or null when none
  /// comes in time.
  Future<String?> command(String key, String text);

  /// Answers that arrived too late for [command] to return them.
  Stream<FleetLateReply> get late;
}

/// Starts a timer. Tests replace it.
typedef FleetTimer = Timer Function(Duration wait, void Function() done);

final fleetTimerProvider = Provider<FleetTimer>((ref) => Timer.new);

/// The longest and shortest waits for a command's answer.
const commandWaitMax = Duration(seconds: 45);
const commandWaitDirect = Duration(seconds: 12);
const commandWaitFlood = Duration(seconds: 20);

/// An answer this long after its command was given up on still counts.
const commandLateFor = Duration(minutes: 2);

/// How long to wait for a repeater's answer to a command that takes
/// [airtime] to send once: there and back over [hops] repeaters, or
/// flooded when [hops] is null.
Duration commandWait({required Duration airtime, required int? hops}) {
  final legs = (hops ?? 4) + 1;
  final estimate = airtime * (legs * 3) + Duration(seconds: 2 * legs);
  final least = hops == null ? commandWaitFlood : commandWaitDirect;
  if (estimate < least) return least;
  return estimate > commandWaitMax ? commandWaitMax : estimate;
}

final _tagged = RegExp(r'^([0-9A-F]{2})\|', caseSensitive: true);

/// A command that is waiting for its answer.
final class PendingCommand {
  PendingCommand._(this.key, this.command, String tag) : tags = [tag];

  /// The repeater it went to.
  final String key;

  /// The command without its tag.
  final String command;

  /// The tag of every attempt; an answer to any of them counts.
  final List<String> tags;
  final _reply = Completer<String?>();
  DateTime? _expired;

  /// What to send for the newest attempt, such as `4F|get name`.
  String get line => '${tags.last}|$command';

  /// The answer without its tag, or null once given up on.
  Future<String?> get reply => _reply.future;
}

/// Pairs console answers with the commands they belong to. Each command
/// goes out with a tag of two hex digits and a bar in front; the repeater
/// puts the same tag in front of its answer.
final class CommandMatcher {
  CommandMatcher({math.Random? random})
    : _next = (random ?? math.Random()).nextInt(256);

  int _next;
  final _open = <PendingCommand>[];
  final _expired = <PendingCommand>[];
  final _late = StreamController<FleetLateReply>.broadcast();

  /// Answers to commands that were already given up on.
  Stream<FleetLateReply> get late => _late.stream;

  String _tag() {
    final used = {for (final p in _open.followedBy(_expired)) ...p.tags};
    for (var i = 0; i < 256; i++) {
      final tag = (_next++ & 0xFF)
          .toRadixString(16)
          .toUpperCase()
          .padLeft(2, '0');
      if (!used.contains(tag)) return tag;
    }
    return '00';
  }

  /// Starts waiting for the answer to [command] sent to [key].
  PendingCommand open(String key, String command) {
    final pending = PendingCommand._(key, command, _tag());
    _open.add(pending);
    return pending;
  }

  /// Gives [pending] one more tag, for sending it again.
  void again(PendingCommand pending) => pending.tags.add(_tag());

  /// Stops waiting for [pending] at [now]. Its answer is still recognised
  /// for [commandLateFor], as a late one.
  void giveUp(PendingCommand pending, DateTime now) {
    if (!_open.remove(pending)) return;
    pending._expired = now;
    _expired.add(pending);
    pending._reply.complete(null);
  }

  /// Takes console [text] that arrived at [now] from the node whose key
  /// starts with [sender] (hex). Answers with a tag nobody is waiting for
  /// are ignored; one without a tag, from old firmware, goes to the oldest
  /// command waiting for that repeater.
  void heard(String sender, String text, DateTime now) {
    _expired.removeWhere((p) => now.difference(p._expired!) > commandLateFor);
    final from = sender.toLowerCase();
    bool mine(PendingCommand p) => p.key.startsWith(from);
    final tag = _tagged.firstMatch(text)?[1];
    if (tag == null) {
      final oldest = _open.where(mine).firstOrNull;
      if (oldest == null) return;
      _open.remove(oldest);
      oldest._reply.complete(text.trim());
      return;
    }
    final body = text.substring(3).trim();
    bool wanted(PendingCommand p) => mine(p) && p.tags.contains(tag);
    final waiting = _open.where(wanted).firstOrNull;
    if (waiting != null) {
      _open.remove(waiting);
      waiting._reply.complete(body);
      return;
    }
    final gone = _expired.where(wanted).firstOrNull;
    if (gone == null) return;
    _expired.remove(gone);
    _late.add((key: gone.key, command: gone.command, reply: body));
  }

  /// Gives up on everything and closes [late].
  void close(DateTime now) {
    for (final p in [..._open]) {
      giveUp(p, now);
    }
    unawaited(_late.close());
  }
}

/// [FleetRadio] over the connected radio.
final class SyncFleetRadio implements FleetRadio {
  SyncFleetRadio(
    this._sync,
    this._store, {
    required this._clock,
    this._timer = Timer.new,
    this._wait = commandWait,
    math.Random? random,
  }) : _matcher = CommandMatcher(random: random) {
    _listening = _sync.incoming.listen((m) {
      if (m.outgoing || m.textType != TextType.cliData.value) return;
      if (!m.thread.startsWith('d:')) return;
      _matcher.heard(m.thread.substring(2), m.body, _clock());
    });
  }

  final MeshSync _sync;
  final MeshStore _store;
  final DateTime Function() _clock;
  final FleetTimer _timer;
  final Duration Function({required Duration airtime, required int? hops})
  _wait;
  final CommandMatcher _matcher;
  late final StreamSubscription<Message> _listening;

  String get _radioKey => _sync.radio!.key;

  @override
  String get radioKey => _radioKey;

  @override
  Stream<FleetLateReply> get late => _matcher.late;

  @override
  Future<bool> knows(String key) async =>
      await _store.contact(_radioKey, key) != null;

  @override
  Future<FleetLogin> login(String key, String password) async =>
      switch (await _sync.login(PublicKey.fromHex(key), password)) {
        LoggedIn(role: ServerRole.admin) => FleetLogin.admin,
        LoggedIn() => FleetLogin.guest,
        LoginRefused() => FleetLogin.refused,
        LoginNoReply() => FleetLogin.noAnswer,
      };

  @override
  Future<ServerStatus?> status(String key) async {
    final radioKey = _radioKey;
    final status = await _sync.requestStatus(PublicKey.fromHex(key));
    if (status != null) {
      // The same history a repeater's own page keeps, so its charts, its
      // report card and battery watch all see what the fleet page asked.
      final at = _clock();
      await keepServerCheck(_store, radioKey, key, status, at);
      await noteRepeaterChecked(_store, radioKey, key, at);
    }
    return status;
  }

  @override
  Future<int?> neighbourCount(String key) =>
      _sync.nodes.neighbourCount(PublicKey.fromHex(key));

  @override
  Future<String?> command(String key, String text) async {
    final contact = await _store.contact(_radioKey, key);
    final route = contact?.outPathLength ?? pathUnknown;
    final hops = route == pathUnknown ? null : route & 0x3F;
    final pending = _matcher.open(key, text);
    try {
      await _sync.sendCommand(PublicKey.fromHex(key), pending.line);
    } on Object {
      _matcher.giveUp(pending, _clock());
      rethrow;
    }
    final airtime = loraAirtime(
      directPacketBytes(pending.line.length, routeBytes: hops ?? 0),
      _sync.radio!.self,
    );
    final timer = _timer(
      _wait(airtime: airtime, hops: hops),
      () => _matcher.giveUp(pending, _clock()),
    );
    try {
      return await pending.reply;
    } finally {
      timer.cancel();
    }
  }

  /// Stops listening for answers.
  void dispose() {
    unawaited(_listening.cancel());
    _matcher.close(_clock());
  }
}

/// The connected radio for the fleet tools, or null with none. Stays the
/// same while the connection does, also when the radio's settings change, so
/// answers on their way still arrive.
final fleetRadioProvider = Provider<FleetRadio?>((ref) {
  final sync = ref.watch(
    connectionProvider.select((c) => c is Connected ? c.sync : null),
  );
  // On another network for a scan, it can't reach anyone they look after.
  final away = ref.watch(awayFromHomeNetworkProvider.select((a) => a != null));
  if (sync == null || away) return null;
  final radio = SyncFleetRadio(
    sync,
    ref.watch(storeProvider),
    clock: ref.watch(safetyClockProvider),
    timer: ref.watch(fleetTimerProvider),
  );
  ref.onDispose(radio.dispose);
  return radio;
});

/// Where admin passwords are kept.
abstract interface class FleetSecrets {
  /// The password saved for [key], or null.
  Future<String?> read(String key);

  /// Saves [password] for [key]. False if this device can't keep it safe.
  Future<bool> write(String key, String password);

  Future<void> delete(String key);
}

/// Passwords in the device's secure storage.
final class SecureFleetSecrets implements FleetSecrets {
  const SecureFleetSecrets();

  static const _storage = FlutterSecureStorage();
  static String _name(String key) => 'fleet_pw_$key';

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: _name(key));
    } on Object {
      return null;
    }
  }

  @override
  Future<bool> write(String key, String password) async {
    try {
      await _storage.write(key: _name(key), value: password);
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: _name(key));
    } on Object {
      // Nothing was kept.
    }
  }
}

final fleetSecretsProvider = Provider<FleetSecrets>(
  (ref) => const SecureFleetSecrets(),
);

/// Whether a password is saved for a repeater.
final fleetHasPasswordProvider = FutureProvider.autoDispose
    .family<bool, String>(
      (ref, key) async =>
          (await ref.watch(fleetSecretsProvider).read(key))?.isNotEmpty ??
          false,
    );
