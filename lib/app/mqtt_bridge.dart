/// MQTT bridge: shares packets the radio hears with servers the person sets
/// up, and can take in what others share there. All of it is off by default.
///
/// What goes out is what the radio heard over the air: message payloads that
/// are encrypted, and public adverts with names, keys and any positions
/// people chose to share. Direct traffic and the person's own traffic each
/// need their own yes.
///
/// What comes in is data from strangers. It is shown, marked as heard over
/// the internet, and goes nowhere else: never to the radio, and nothing that
/// answers, alerts or acts by itself ever sees it.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mqtt_client/mqtt_client.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'about.dart';
import 'connection.dart';
import 'coverage_sharing.dart' show coverageOnWifiProvider;
import 'cover_mode.dart';
import 'internet_posts.dart';
import 'demo_mode.dart';
import 'mqtt_backlog.dart';
import 'mqtt_client.dart';
import 'mqtt_packets.dart';
import 'mqtt_servers.dart';
import 'network_look.dart';
import 'network_stats_share.dart' show OwnRadio, readHeard;
import 'safety.dart';

export 'mqtt_servers.dart';

/// The name this app gives itself to a server.
const mqttAppName = 'NOTORYX Independent';

// The connection itself

/// A message to publish.
typedef MqttNote = ({String topic, String message});

/// What it takes to connect to a server.
final class MqttDial {
  const MqttDial({
    required this.server,
    required this.clientId,
    this.username,
    this.password,
    this.will,
  });

  final MqttServer server;
  final String clientId;
  final String? username;
  final String? password;

  /// What the server says for us when the connection is lost.
  final MqttNote? will;
}

/// Why a connection didn't work.
enum MqttProblem {
  /// Not reached, or the connection was lost. Tried again.
  unreachable,

  /// The user name, password or token was refused.
  signIn,

  /// The server couldn't prove who it is, or doesn't speak TLS.
  certificate,

  /// No encryption, and the server is not on the local network.
  clearText,

  /// The radio didn't sign the token.
  signing,

  /// This device can't keep or read secrets, so there is no key.
  secureStorage,

  /// The settings can't be used as they are.
  settings;

  /// Whether trying again by itself can help.
  bool get passes => this == unreachable || this == signing;
}

/// Thrown by [MqttSink.connect].
final class MqttFailure implements Exception {
  const MqttFailure(this.problem, [this.detail = '']);

  final MqttProblem problem;
  final String detail;

  @override
  String toString() => 'MqttFailure: ${problem.name} $detail';
}

/// One connection to a server. Tests replace it.
abstract interface class MqttSink {
  /// Throws an [MqttFailure] when it doesn't work.
  Future<void> connect(MqttDial dial);

  void publish(String topic, String message, {bool retain = false});
  void subscribe(String topic);

  /// What the server sends for the topics subscribed to. A message that was
  /// too long to be taken in comes as an empty one.
  Stream<({String topic, Uint8List payload})> get messages;

  /// Done when the connection is lost without [close].
  Future<void> get lost;

  /// Also ends a connection that is still being made.
  Future<void> close();
}

final class BrokerSink implements MqttSink {
  BoundedMqttClient? _client;
  final _messages =
      StreamController<({String topic, Uint8List payload})>.broadcast();
  final _lost = Completer<void>();
  bool _closing = false;

  static const _timeout = Duration(seconds: 10);

  /// The longest message let in: [mqttMaxIncoming] and room for its topic.
  static const _longest = mqttMaxIncoming + 1024;

  @override
  Stream<({String topic, Uint8List payload})> get messages => _messages.stream;

  @override
  Future<void> get lost => _lost.future;

  /// The address to connect to. Without encryption a name is looked up
  /// first, so that `.local` can't lead to somewhere on the internet.
  static Future<String> _address(MqttServer s) async {
    final host = bareHost(s.host.trim());
    if (s.tls || s.carriedOver) return host;
    if (InternetAddress.tryParse(host) case final address?) {
      if (isLocalAddress(address)) return host;
      throw const MqttFailure(MqttProblem.clearText);
    }
    final found = await InternetAddress.lookup(host).timeout(_timeout);
    final local = found.where(isLocalAddress).firstOrNull;
    if (local == null || !isLocalHost(host)) {
      throw const MqttFailure(MqttProblem.clearText);
    }
    return local.address;
  }

  @override
  Future<void> connect(MqttDial dial) async {
    final s = dial.server;
    BoundedMqttClient? client;
    try {
      final host = await _address(s);
      final server = s.webSocket
          ? Uri(
              scheme: s.tls ? 'wss' : 'ws',
              host: host,
              path: s.path,
            ).toString()
          : host;
      client = BoundedMqttClient(server, dial.clientId, s.port)
        ..bound = _buffer
        // For a WebSocket the address says whether it is encrypted.
        ..secure = s.tls && !s.webSocket
        ..useWebSocket = s.webSocket
        ..keepAlivePeriod = 30
        ..disconnectOnNoResponsePeriod = 20
        ..connectTimeoutPeriod = _timeout.inMilliseconds
        ..connectionTimeout = _timeout.inMilliseconds
        ..autoReconnect = false
        ..onDisconnected = _onDisconnected
        ..setProtocolV311()
        ..logging(on: false);
      if (s.webSocket) client.websocketProtocols = const ['mqtt'];
      final hello = MqttConnectMessage()
          .withClientIdentifier(dial.clientId)
          .startClean();
      if (dial.will case final will?) {
        hello
            .withWillTopic(will.topic)
            .withWillMessage(will.message)
            .withWillQos(MqttQos.atMostOnce)
            .withWillRetain();
      }
      client.connectionMessage = hello;
      if (_closing) throw const MqttFailure(MqttProblem.unreachable);
      _client = client;
      await client.connect(dial.username, dial.password);
      if (_closing) throw const MqttFailure(MqttProblem.unreachable);
      client.updates?.listen((batch) {
        for (final m in batch) {
          final message = m.payload;
          if (message is! MqttPublishMessage || _messages.isClosed) continue;
          _messages.add((
            topic: m.topic,
            payload: Uint8List.fromList(message.payload.message),
          ));
        }
      });
    } on Object catch (e) {
      _closing = true;
      final code = client?.connectionStatus?.returnCode;
      try {
        client?.letGo();
      } on Object {
        // Never got as far as a connection.
      }
      throw _why(e, code);
    }
  }

  static MqttFailure _why(Object e, MqttConnectReturnCode? code) {
    if (e is MqttFailure) return e;
    if (code == MqttConnectReturnCode.badUsernameOrPassword ||
        code == MqttConnectReturnCode.notAuthorized) {
      return MqttFailure(MqttProblem.signIn, '$code');
    }
    // One cut short is a bad connection, not a bad certificate.
    if (e is TlsException && !e.message.contains('terminated')) {
      // Only the reason's code: the rest may name the server.
      final code = RegExp('[A-Z]+(_[A-Z]+)+').stringMatch('${e.osError}');
      return MqttFailure(MqttProblem.certificate, code ?? '');
    }
    return MqttFailure(MqttProblem.unreachable, '${e.runtimeType}');
  }

  BoundedBuffer _buffer() => BoundedBuffer(
    most: _longest,
    onTooLong: ({required published}) {
      if (!published || _messages.isClosed) return;
      _messages.add((topic: '', payload: Uint8List(0)));
    },
    onNonsense: () => _client?.disconnect(),
  );

  void _onDisconnected() {
    if (!_closing && !_lost.isCompleted) _lost.complete();
  }

  @override
  void publish(String topic, String message, {bool retain = false}) {
    final payload = MqttClientPayloadBuilder()..addUTF8String(message);
    _client!.publishMessage(
      topic,
      MqttQos.atMostOnce,
      payload.payload!,
      retain: retain,
    );
  }

  @override
  void subscribe(String topic) => _client!.subscribe(topic, MqttQos.atMostOnce);

  @override
  Future<void> close() async {
    _closing = true;
    _client?.letGo();
    _client = null;
    await _messages.close();
  }
}

final mqttSinkProvider = Provider<MqttSink Function()>((ref) => BrokerSink.new);

// How it goes

/// Where a server's connection is.
enum MqttPhase {
  off,

  /// Switched on, but no radio is connected.
  waitingForRadio,

  /// Wi-Fi only, and the phone isn't on Wi-Fi.
  waitingForWifi,
  connecting,
  connected,

  /// Tries again by itself.
  retrying,

  /// Stopped: trying again wouldn't help until something is changed.
  failed,
}

/// How one server is doing.
final class MqttStatus {
  const MqttStatus({
    this.phase = MqttPhase.off,
    this.problem,
    this.attempt = 0,
    this.sent = 0,
    this.waiting = 0,
    this.limited = false,
    this.leftOut = 0,
    this.fresh = 0,
    this.repeats = 0,
    this.refused = 0,
    this.observer = '',
  });

  final MqttPhase phase;

  /// What went wrong last, until it works again.
  final MqttProblem? problem;

  /// Failed tries in a row.
  final int attempt;

  /// Packets sent, and packets waiting to be.
  final int sent;
  final int waiting;

  /// Whether sending waits because a minute's worth has gone out.
  final bool limited;

  /// Packets not sent because of the choices about what to share.
  final int leftOut;

  /// Packets from others: new ones, ones already seen, and ones that aren't
  /// what they should be or came too fast.
  final int fresh;
  final int repeats;
  final int refused;

  /// The public key packets are sent under.
  final String observer;

  MqttStatus copyWith({
    MqttPhase? phase,
    MqttProblem? Function()? problem,
    int? attempt,
    int? sent,
    int? waiting,
    bool? limited,
    int? leftOut,
    int? fresh,
    int? repeats,
    int? refused,
    String? observer,
  }) => MqttStatus(
    phase: phase ?? this.phase,
    problem: problem == null ? this.problem : problem(),
    attempt: attempt ?? this.attempt,
    sent: sent ?? this.sent,
    waiting: waiting ?? this.waiting,
    limited: limited ?? this.limited,
    leftOut: leftOut ?? this.leftOut,
    fresh: fresh ?? this.fresh,
    repeats: repeats ?? this.repeats,
    refused: refused ?? this.refused,
    observer: observer ?? this.observer,
  );
}

/// How each server is doing, by its id.
final mqttStatusProvider =
    NotifierProvider<MqttStatusNotifier, Map<String, MqttStatus>>(
      MqttStatusNotifier.new,
    );

class MqttStatusNotifier extends Notifier<Map<String, MqttStatus>> {
  @override
  Map<String, MqttStatus> build() => const {};

  void set(String id, MqttStatus? status) => state = {
    for (final e in state.entries)
      if (e.key != id) e.key: e.value,
    id: ?status,
  };
}

/// The last packets others shared, the newest first. Only in memory.
final mqttFeedProvider = NotifierProvider<MqttFeed, List<MqttHeard>>(
  MqttFeed.new,
);

class MqttFeed extends Notifier<List<MqttHeard>> {
  static const most = 100;

  @override
  List<MqttHeard> build() {
    // The cover empties it.
    ref.watch(coverModeProvider);
    return const [];
  }

  void add(MqttHeard heard) => state = [heard, ...state.take(most - 1)];
}

/// Whether the connected radio is a practice one with made up packets.
/// Nothing of those may leave the phone or be mixed with real ones: whoever
/// adds such a radio says so here, and the bridge stays off.
final mqttPracticeRadioProvider = Provider<bool>(
  (ref) => ref.watch(demoModeProvider),
);

// One server at work

/// How long to wait after each failed try. After the last one it goes on
/// trying, [mqttSlowRetry] apart: a phone can be out of reach for hours.
const mqttRetryWaits = [
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 16),
  Duration(seconds: 32),
  Duration(seconds: 32),
  Duration(seconds: 32),
];
const mqttSlowRetry = Duration(minutes: 5);

/// The most packets taken in from a server in a minute.
const mqttMaxTakenIn = 600;

/// Where a session gets what it needs from the rest of the app.
final class MqttSessionTools {
  const MqttSessionTools({
    required this.store,
    required this.editor,
    required this.sink,
    required this.onWifi,
    required this.clock,
    required this.sign,
    required this.self,
    required this.device,
    required this.mayBeOwn,
    required this.version,
    required this.log,
    required this.onStatus,
    required this.onHeard,
  });

  final MeshStore store;
  final MqttServerEditor editor;
  final MqttSink Function() sink;
  final Future<bool> Function() onWifi;
  final DateTime Function() clock;

  /// Signs with the radio's own key.
  final Future<List<int>> Function(List<int> data) sign;
  final SelfInfo? Function() self;
  final DeviceInfo? Function() device;

  /// Whether a packet was, or could have been, sent by this app or its radio.
  final bool Function(Uint8List raw) mayBeOwn;
  final Future<String> Function() version;
  final void Function(String line) log;
  final void Function(MqttStatus status) onStatus;
  final void Function(MqttHeard heard) onHeard;
}

/// Keeps one server connected and sends it what the radio hears, for as long
/// as the person wants it, a radio is connected and the cover is down.
final class MqttSession {
  MqttSession({
    required this.server,
    required this.radioKey,
    required this._tools,
    this._after,
  });

  final MqttServer server;

  /// The end of the session before this one for the same server, which
  /// still saves what is waiting.
  final Future<void>? _after;

  /// The radio's public key in hex.
  final String radioKey;
  final MqttSessionTools _tools;

  final _backlog = MqttBacklog();
  final _limit = MinuteLimit();
  final _queued = LastSeen(512);
  final _heard = LastSeen(2048);
  final _takenIn = MinuteLimit(mqttMaxTakenIn);

  MqttSink? _sink;

  /// The connection being made.
  MqttSink? _opening;

  /// The next try, or the next look for Wi-Fi.
  Timer? _next;
  Timer? _send;
  Timer? _save;
  Timer? _renew;
  Timer? _steady;
  Timer? _wifi;
  Timer? _tell;

  /// Whether sending may start.
  bool _ready = false;
  bool _closed = false;
  int _failures = 0;

  /// Goes up with each connection, so that a late answer to an old one is
  /// known.
  int _round = 0;

  String _observer = '';
  ed.PrivateKey? _ownKey;
  MqttStatus _status = const MqttStatus();

  String get _waitingSetting =>
      '${MqttServerEditor.waitingPrefix(server.id)}$radioKey';

  DateTime get _now => _tools.clock();

  /// Starts for the first time. Call it once.
  Future<void> start() async {
    _set(_status.copyWith(phase: MqttPhase.connecting));
    await _takeOver();
    if (_closed) return;
    _save = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_keep()),
    );
    await _connect();
  }

  /// Puts the packets saved before in front of the ones heard since. Once,
  /// and only when the session before has saved its own.
  Future<void> _takeOver() => _takenOver ??= () async {
    await _after;
    try {
      final stored = await _tools.store.setting(_waitingSetting);
      _backlog.restore(stored, _now);
    } on Object catch (e) {
      _tools.log('MQTT: waiting packets unreadable (${e.runtimeType})');
    }
  }();
  Future<void>? _takenOver;

  /// Tries now instead of waiting for the next time.
  void tryNow() {
    if (_closed || _sink != null || _status.phase == MqttPhase.connecting) {
      return;
    }
    _failures = 0;
    _next?.cancel();
    unawaited(_connect());
  }

  /// Starts over with short waits, now that the phone has a network again.
  /// With [cutOff] the one it was connected over is gone.
  void networkBack({required bool cutOff}) {
    if (_closed) return;
    final sink = _sink;
    if (sink != null) {
      if (!cutOff) return;
      _drop();
      unawaited(sink.close());
      _failures = 0;
      unawaited(_connect());
      return;
    }
    _failures = 0;
    if (_status.phase == MqttPhase.retrying ||
        _status.phase == MqttPhase.waitingForWifi) {
      tryNow();
    }
  }

  // Connecting

  Future<void> _connect({String? token}) async {
    final round = ++_round;
    bool stale() => _closed || round != _round;
    _next?.cancel();
    _set(_status.copyWith(phase: MqttPhase.connecting));
    MqttSink? sink;
    try {
      if (mqttFaults(server).isNotEmpty) {
        throw const MqttFailure(MqttProblem.settings);
      }
      if (server.wifiOnly && !await _tools.onWifi()) {
        if (stale()) return;
        _set(_status.copyWith(phase: MqttPhase.waitingForWifi));
        _next = Timer(const Duration(seconds: 30), () => unawaited(_connect()));
        return;
      }
      await _pickObserver();
      final signIn = await _credentials(token);
      final version = await _tools.version();
      if (stale()) return;
      _version = version;
      sink = _opening = _tools.sink();
      final announces = server.share && server.ownTopic == null;
      await sink.connect(
        MqttDial(
          server: server,
          clientId: server.clientId.isEmpty
              ? 'notoryx-${radioKey.substring(0, 12)}'
              : server.clientId,
          username: signIn.user,
          password: signIn.password,
          will: announces ? _presence(online: false) : null,
        ),
      );
      if (stale()) {
        unawaited(sink.close());
        return;
      }
      _sink = sink;
      _opening = null;
      final current = sink;
      unawaited(
        sink.lost.then((_) {
          if (_closed || _sink != current) return;
          _drop();
          _failed(const MqttFailure(MqttProblem.unreachable, 'lost'));
        }),
      );
      if (announces) {
        final hello = _presence(online: true);
        sink.publish(hello.topic, hello.message, retain: true);
      }
      if (server.listens) {
        sink.messages.listen(_takeIn);
        sink.subscribe(mqttListenTopic(server));
      }
      _set(_status.copyWith(phase: MqttPhase.connected, problem: () => null));
      _tools.log('MQTT server ${server.id}: connected');
      // A server that lets us in and at once throws us out again still
      // counts as failing.
      _steady = Timer(const Duration(seconds: 30), () {
        _failures = 0;
        _set(_status.copyWith(attempt: 0));
      });
      _send = Timer(const Duration(seconds: 2), () {
        _ready = true;
        _pump();
      });
      if (server.wifiOnly) {
        _wifi = Timer.periodic(
          const Duration(seconds: 30),
          (_) => unawaited(_checkWifi()),
        );
      }
      if (server.signIn == MqttSignIn.token) {
        _renewIn(mqttTokenLife - mqttTokenEarly);
      }
    } on Object catch (e) {
      if (sink != null) unawaited(sink.close());
      if (stale()) return;
      _opening = null;
      _failed(
        e is MqttFailure
            ? e
            : MqttFailure(MqttProblem.unreachable, '${e.runtimeType}'),
      );
    }
  }

  String _version = '';

  Future<void> _pickObserver() async {
    if (!server.separateKey) {
      _observer = radioKey;
    } else if (_ownKey == null) {
      try {
        final seed = await _tools.editor.keySeed(server.id);
        final key = ed.newKeyFromSeed(Uint8List.fromList(seed));
        _ownKey = key;
        _observer = toHex(ed.public(key).bytes);
      } on Object {
        throw const MqttFailure(MqttProblem.secureStorage);
      }
    }
    _set(_status.copyWith(observer: _observer));
  }

  Future<({String? user, String? password})> _credentials(String? token) async {
    switch (server.signIn) {
      case MqttSignIn.none:
        return (user: null, password: null);
      case MqttSignIn.password:
        String? password;
        try {
          password = await _tools.editor.password(server);
        } on Object {
          // Nothing kept: the server says whether that is enough.
        }
        return (
          user: server.username.isEmpty ? null : server.username,
          password: (password ?? '').isEmpty ? null : password,
        );
      case MqttSignIn.token:
        return (
          user: mqttTokenUser(_observer),
          password: token ?? await _makeToken(),
        );
    }
  }

  Future<String> _makeToken() async {
    final key = _ownKey;
    try {
      return await mqttToken(
        observer: _observer,
        host: server.host,
        now: _now,
        app: mqttAppName,
        version: await _tools.version(),
        sign: key == null
            ? (data) => _tools.sign(data).timeout(const Duration(seconds: 15))
            : (data) async => ed.sign(key, Uint8List.fromList(data)),
      );
    } on Object catch (e) {
      throw MqttFailure(MqttProblem.signing, '${e.runtimeType}');
    }
  }

  /// Makes a new token while the old one still works, then starts over with
  /// it. If that fails it is tried again every minute.
  void _renewIn(Duration wait) {
    _renew?.cancel();
    _renew = Timer(wait, () async {
      final round = _round;
      try {
        final token = await _makeToken();
        if (_closed || round != _round) return;
        final old = _sink;
        _drop();
        unawaited(old?.close());
        await _connect(token: token);
      } on Object {
        if (!_closed && round == _round) _renewIn(const Duration(minutes: 1));
      }
    });
  }

  Future<void> _checkWifi() async {
    if (_sink == null || await _tools.onWifi()) return;
    final sink = _sink;
    if (_closed || sink == null) return;
    // Said goodbye to without another word: this would be mobile data.
    _drop();
    unawaited(sink.close());
    unawaited(_connect());
  }

  /// Lets go of the connection.
  void _drop() {
    _sink = null;
    _ready = false;
    for (final t in [_send, _renew, _steady, _wifi]) {
      t?.cancel();
    }
  }

  void _failed(MqttFailure failure) {
    _failures++;
    // By its id: the name and address say where the person connects to.
    _tools.log(
      'MQTT server ${server.id}: ${failure.problem.name} ${failure.detail}',
    );
    final again = failure.problem.passes;
    _set(
      _status.copyWith(
        phase: again ? MqttPhase.retrying : MqttPhase.failed,
        problem: () => failure.problem,
        attempt: _failures,
      ),
    );
    if (!again) return;
    _next = Timer(
      _failures > mqttRetryWaits.length
          ? mqttSlowRetry
          : mqttRetryWaits[_failures - 1],
      () => unawaited(_connect()),
    );
  }

  MqttNote _presence({required bool online}) => (
    topic: mqttStatusTopic(server, _observer),
    message: mqttStatusMessage(
      online: online,
      at: _now,
      observer: _observer,
      self: _tools.self(),
      device: _tools.device(),
      client: '$mqttAppName/$_version',
    ),
  );

  // Out

  /// Notes a packet the radio heard.
  void heard(RxLog rx) {
    if (_closed || !server.share) return;
    final packet = readHeard(rx.packet);
    final own = _tools.mayBeOwn(rx.packet);
    if (!mqttMayShare(server, packet?.kind, own: own)) {
      _set(_status.copyWith(leftOut: _status.leftOut + 1));
      return;
    }
    if (!_queued.add(toHex(rx.packet))) return;
    // It is in the queue from here until it is sent, so the limit holds it
    // back but never loses it.
    _backlog.add(
      WaitingPacket(
        raw: rx.packet,
        snr: rx.snr,
        rssi: rx.rssi,
        at: _now,
        own: own,
      ),
      _now,
    );
    _pump();
  }

  void _pump() {
    final sink = _sink;
    if (_closed || sink == null || !_ready) {
      _set(_status.copyWith(waiting: _backlog.length, limited: false));
      return;
    }
    var sent = _status.sent;
    var limited = false;
    _backlog.trim(_now);
    while (!_backlog.isEmpty) {
      final p = _backlog.first!;
      // Asked again: the choices may have changed since it was heard.
      final message = mqttMayShare(server, readHeard(p.raw)?.kind, own: p.own)
          ? _message(p)
          : null;
      if (message == null) {
        _backlog.removeFirst();
        continue;
      }
      final wait = _limit.wait(_now);
      if (wait > Duration.zero) {
        limited = true;
        _send?.cancel();
        _send = Timer(wait, _pump);
        break;
      }
      try {
        sink.publish(mqttPacketTopic(server, _observer), message);
      } on Object catch (e) {
        // Still first in line for the next connection.
        _drop();
        unawaited(sink.close());
        _failed(MqttFailure(MqttProblem.unreachable, '${e.runtimeType}'));
        break;
      }
      _backlog.removeFirst();
      _limit.sent(_now);
      sent++;
    }
    _set(
      _status.copyWith(sent: sent, waiting: _backlog.length, limited: limited),
    );
  }

  String? _message(WaitingPacket p) => server.ownTopic != null
      ? packetJson(
          RxLog(snr: p.snr, rssi: p.rssi, packet: p.raw),
          radioKey: _observer,
          at: p.at,
        )
      : mqttPacketMessage(
          raw: p.raw,
          snr: p.snr,
          rssi: p.rssi,
          at: p.at,
          observer: _observer,
          name: _tools.self()?.name ?? '',
        );

  /// Saves what waits, if that changed.
  Future<void> _keep() async {
    if (!_backlog.changed) return;
    try {
      final json = _backlog.toJson();
      await (_backlog.isEmpty
          ? _tools.store.removeSetting(_waitingSetting)
          : _tools.store.saveSetting(_waitingSetting, json));
    } on Object catch (e) {
      _tools.log('MQTT: waiting packets not saved (${e.runtimeType})');
    }
  }

  // In

  void _takeIn(({String topic, Uint8List payload}) message) {
    if (_closed) return;
    final now = _now;
    MqttHeard? heard;
    if (_takenIn.wait(now) == Duration.zero) {
      _takenIn.sent(now);
      heard = readMqttMessage(message.topic, message.payload, now);
    }
    if (heard == null) {
      _set(_status.copyWith(refused: _status.refused + 1));
      return;
    }
    // What this phone shared itself comes back too.
    final ours =
        heard.observer == _observer.toUpperCase() ||
        heard.observer == radioKey.toUpperCase();
    if (ours || !_heard.add(heard.hash)) {
      _set(_status.copyWith(repeats: _status.repeats + 1));
      return;
    }
    _set(_status.copyWith(fresh: _status.fresh + 1));
    _tools.onHeard(heard);
  }

  // The rest

  /// Shows [next], at most four times a second unless the phase changes.
  void _set(MqttStatus next) {
    if (_closed) return;
    final turned = next.phase != _status.phase;
    _status = next;
    if (turned) {
      _tell?.cancel();
      _tell = null;
      _tools.onStatus(next);
      return;
    }
    _tell ??= Timer(const Duration(milliseconds: 250), () {
      _tell = null;
      if (!_closed) _tools.onStatus(_status);
    });
  }

  /// Stops. With [goodbye] the server is told that this observer left;
  /// without it nothing more is sent. [forget] is asked last, and says
  /// whether to drop what is waiting instead of keeping it.
  Future<void> close({required bool goodbye, bool Function()? forget}) async {
    if (_closed) return;
    final sink = _sink;
    _closed = true;
    _drop();
    unawaited(_opening?.close());
    for (final t in [_next, _save, _tell]) {
      t?.cancel();
    }
    if (sink != null) {
      try {
        if (goodbye && server.share && server.ownTopic == null) {
          final bye = _presence(online: false);
          sink.publish(bye.topic, bye.message, retain: true);
          // Closing right away would cut it off.
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      } on Object {
        // Already gone: the server says it for us.
      }
      await sink.close();
    }
    await _takeOver();
    if (!(forget?.call() ?? false)) return _keep();
    try {
      await _tools.store.removeSetting(_waitingSetting);
    } on Object catch (e) {
      _tools.log('MQTT: waiting packets not dropped (${e.runtimeType})');
    }
  }
}

/// Whether the phone has no network at all, as far as the servers care.
final mqttOfflineProvider = NotifierProvider<MqttOffline, bool>(
  MqttOffline.new,
);

class MqttOffline extends Notifier<bool> {
  @override
  bool build() => false;

  void set({required bool offline}) => state = offline;
}

// All of them

/// Runs a session for every server that is switched on, while a radio is
/// connected. After a restart it starts again by itself: the radio connects
/// again, and this follows it.
final mqttBridgeProvider = Provider<MqttBridge>((ref) {
  final bridge = MqttBridge(ref);
  ref
    ..listen(mqttServersProvider, (_, _) => bridge._follow())
    ..listen(connectionProvider, (_, _) => bridge._follow())
    ..listen(coverModeProvider, (_, _) => bridge._follow())
    ..listen(mqttPracticeRadioProvider, (_, _) => bridge._follow())
    ..onDispose(bridge._stop);
  Future.microtask(bridge._follow);
  return bridge;
});

/// See [mqttBridgeProvider].
class MqttBridge {
  MqttBridge(this._ref);

  final Ref _ref;
  final _sessions = <String, ({MqttSession session, MqttServer server})>{};

  /// Sessions on their way out, by their server's id.
  final _ending = <String, Future<void>>{};
  StreamSubscription<RxLog>? _heard;
  StreamSubscription<List<Channel>>? _channels;
  InternetPostKeeper? _posts;
  MeshSync? _sync;

  /// The radio's channels, or null until they are known, and every name it
  /// had since it connected.
  List<Channel>? _known;
  final _names = <String>{};
  bool _stopped = false;

  /// Watches for the internet to come back, while there is a server to
  /// connect to.
  NetworkLook? _look;

  void _networkChanged(NetworkChange change) {
    if (_stopped) return;
    final gone = change == NetworkChange.gone;
    _ref.read(mqttOfflineProvider.notifier).set(offline: gone);
    if (gone) return;
    for (final s in _sessions.values) {
      s.session.networkBack(cutOff: change == NetworkChange.replaced);
    }
  }

  /// Tries server [id] now instead of waiting.
  void tryNow(String id) => _sessions[id]?.session.tryNow();

  /// The radio to work for, or null while nothing may be sent or taken in:
  /// this is the one place that decides it.
  Connected? get _radio => switch (_ref.read(connectionProvider)) {
    final Connected c
        when !_ref.read(coverModeProvider) &&
            !_ref.read(mqttPracticeRadioProvider) =>
      c,
    _ => null,
  };

  void _follow() {
    if (_stopped) return;
    final radio = _radio;
    final servers = _ref.read(mqttServersProvider).value;
    if (servers == null) return;
    final cover = _ref.read(coverModeProvider);
    final changedRadio = radio?.sync != _sync;
    if (changedRadio) _listen(radio);

    final wanted = {
      if (radio != null)
        for (final s in servers)
          if (s.enabled) s.id: s,
    };
    final status = _ref.read(mqttStatusProvider.notifier);
    for (final id in _sessions.keys.toList()) {
      final running = _sessions[id]!;
      if (!changedRadio && wanted[id] == running.server) continue;
      _sessions.remove(id);
      _end(id, running.session, goodbye: !cover);
    }
    for (final s in servers) {
      if (wanted.containsKey(s.id)) continue;
      status.set(
        s.id,
        MqttStatus(
          phase: s.enabled ? MqttPhase.waitingForRadio : MqttPhase.off,
        ),
      );
    }
    for (final id in _ref.read(mqttStatusProvider).keys.toList()) {
      if (!servers.any((s) => s.id == id)) status.set(id, null);
    }
    if (wanted.isEmpty) {
      _look?.close();
      _look = null;
      _ref.read(mqttOfflineProvider.notifier).set(offline: false);
    } else {
      _look ??= NetworkLook(
        _ref.read(networkAddressesProvider),
        _networkChanged,
      );
    }
    if (radio == null) return;
    for (final s in wanted.values) {
      if (_sessions.containsKey(s.id)) continue;
      final session = _session(s, radio);
      _sessions[s.id] = (session: session, server: s);
      unawaited(session.start());
    }
  }

  /// Closes [session] and remembers that until it is done.
  void _end(String id, MqttSession session, {required bool goodbye}) {
    late final Future<void> done;
    done = session
        .close(
          goodbye: goodbye,
          // Switched off or removed, maybe only since.
          forget: () {
            if (_stopped) return false;
            final now = _ref.read(mqttServersProvider).value;
            return now != null && !now.any((s) => s.id == id && s.enabled);
          },
        )
        .whenComplete(() {
          if (_ending[id] == done) unawaited(_ending.remove(id));
        });
    _ending[id] = done;
  }

  /// This app's own radio under each of its names, for [mqttMayBeOwn].
  List<OwnRadio> _own(Connected radio) {
    final channels = _known;
    if (channels == null) return const [];
    _names.add(radio.sync.radio?.self.name ?? radio.radio.self.name);
    return [
      for (final name in _names)
        OwnRadio(
          key: radio.radio.key,
          name: name,
          channelSecrets: [for (final c in channels) c.secret],
        ),
    ];
  }

  MqttSession _session(MqttServer server, Connected radio) {
    // The name can be changed while connected, so it is asked for each time.
    ConnectedRadio? now() => radio.sync.radio;
    return MqttSession(
      server: server,
      radioKey: radio.radio.key,
      after: _ending[server.id],
      tools: MqttSessionTools(
        store: _ref.read(storeProvider),
        editor: _ref.read(mqttServerEditorProvider),
        sink: _ref.read(mqttSinkProvider),
        onWifi: _ref.read(coverageOnWifiProvider),
        clock: _ref.read(safetyClockProvider),
        sign: radio.sync.sign,
        self: () => now()?.self,
        device: () => now()?.device,
        mayBeOwn: (raw) =>
            radio.sync.wasResent(raw) || mqttMayBeOwn(raw, _own(radio)),
        version: () async {
          try {
            final about = _ref.read(appVersionProvider.future);
            return (await about.timeout(const Duration(seconds: 5))).version;
          } on Object {
            return 'unknown';
          }
        },
        log: _ref.read(connectionLogProvider).add,
        onStatus: (s) {
          if (_stopped) return;
          _ref.read(mqttStatusProvider.notifier).set(server.id, s);
        },
        onHeard: (h) {
          if (_stopped) return;
          _ref.read(mqttFeedProvider.notifier).add(h);
          _posts?.heard(h.packet);
        },
      ),
    );
  }

  /// Follows [radio]'s packets and channels, or nobody's.
  void _listen(Connected? radio) {
    unawaited(_heard?.cancel());
    unawaited(_channels?.cancel());
    unawaited(_posts?.close());
    _heard = null;
    _channels = null;
    _posts = null;
    _known = null;
    _names.clear();
    _sync = radio?.sync;
    if (radio == null) return;
    final key = radio.radio.key;
    final store = _ref.read(storeProvider);
    final posts = _posts = InternetPostKeeper(
      store: store,
      radioKey: key,
      clock: _ref.read(safetyClockProvider),
    );
    _channels = store.watchChannels(key).listen((list) {
      _known = list;
      posts.channels = list;
    }, onError: (Object _) {});
    _heard = radio.sync.heard.listen((rx) {
      for (final s in _sessions.values) {
        s.session.heard(rx);
      }
    });
  }

  void _stop() {
    _stopped = true;
    _look?.close();
    unawaited(_heard?.cancel());
    unawaited(_channels?.cancel());
    unawaited(_posts?.close());
    for (final s in _sessions.values) {
      unawaited(s.session.close(goodbye: true));
    }
    _sessions.clear();
  }
}
