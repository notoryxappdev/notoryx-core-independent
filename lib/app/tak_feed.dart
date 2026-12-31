/// Sharing with TAK: sends where the mesh's nodes are to a TAK app or
/// server as Cursor on Target, and can show the positions TAK users send
/// on the map. Both are off unless turned on.
///
/// Everything goes over plain UDP, unencrypted. What goes out is this
/// radio's position and the positions other nodes chose to advertise.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'node_sort.dart';
import 'safety.dart' show safetyClockProvider;
import 'tak_cot.dart';
import 'time_ago.dart';

/// Where the settings are kept, as JSON.
const takSetting = 'tak_feed';

/// How often positions go out, and how often old ones are cleared away.
const takSendEvery = Duration(seconds: 30);

/// Only nodes heard this recently are sent.
const takHeardWithin = Duration(hours: 24);

/// The most positions sent in one round.
const takMostSent = 500;

/// The most positions from TAK kept for the map.
const takMostShown = 500;

/// The group TAK apps send their positions to on a local network.
const takGroup = '239.2.3.1';

/// How often, at most, what was heard is handed to the map. A busy network
/// would otherwise redraw it for every datagram.
const takPublishEvery = Duration(seconds: 1);

/// Whether [port] is one a datagram can go to.
bool takPortOk(int port) => port >= 1 && port <= 65535;

/// What the person has set up.
final class TakConfig {
  const TakConfig({
    this.enabled = false,
    this.host = '127.0.0.1',
    this.port = 4242,
    this.showOnMap = false,
    this.listenPort = 6969,
    this.joinGroup = true,
  });

  /// Reads saved settings. Anything unreadable gives the defaults, off.
  factory TakConfig.fromJson(String? raw) {
    if (raw == null) return const TakConfig();
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      const d = TakConfig();
      final host = j['host'];
      final port = j['port'];
      final listenPort = j['listenPort'];
      return TakConfig(
        enabled: j['enabled'] == true,
        host: host is String ? host : d.host,
        port: port is int ? port : d.port,
        showOnMap: j['showOnMap'] == true,
        listenPort: listenPort is int ? listenPort : d.listenPort,
        joinGroup: j['joinGroup'] != false,
      );
    } on Object {
      return const TakConfig();
    }
  }

  /// Whether positions are sent out.
  final bool enabled;
  final String host;
  final int port;

  /// Whether positions from TAK are listened for and drawn on the map.
  final bool showOnMap;
  final int listenPort;

  /// Whether to also listen on [takGroup].
  final bool joinGroup;

  /// Whether there is somewhere to send to.
  bool get canSend => host.trim().isNotEmpty && takPortOk(port);

  TakConfig copyWith({
    bool? enabled,
    String? host,
    int? port,
    bool? showOnMap,
    int? listenPort,
    bool? joinGroup,
  }) => TakConfig(
    enabled: enabled ?? this.enabled,
    host: host ?? this.host,
    port: port ?? this.port,
    showOnMap: showOnMap ?? this.showOnMap,
    listenPort: listenPort ?? this.listenPort,
    joinGroup: joinGroup ?? this.joinGroup,
  );

  String toJson() => jsonEncode({
    'enabled': enabled,
    'host': host,
    'port': port,
    'showOnMap': showOnMap,
    'listenPort': listenPort,
    'joinGroup': joinGroup,
  });
}

/// The saved settings. They outlive the app.
class TakSettings extends AsyncNotifier<TakConfig> {
  @override
  Future<TakConfig> build() async =>
      TakConfig.fromJson(await ref.read(storeProvider).setting(takSetting));

  Future<void> save(TakConfig config) async {
    await ref.read(storeProvider).saveSetting(takSetting, config.toJson());
    state = AsyncData(config);
  }
}

final takSettingsProvider = AsyncNotifierProvider<TakSettings, TakConfig>(
  TakSettings.new,
);

/// A node to tell TAK about.
typedef TakNode = ({
  String publicKey,
  String name,
  NodeType type,
  double latitude,
  double longitude,

  /// When it was last heard; null for this radio itself.
  DateTime? heard,
});

/// The nodes to send at [now]: this radio when it has a position, then
/// every contact and node heard nearby that has one and was heard within
/// [takHeardWithin]. A node on both lists is sent once.
List<TakNode> takNodes({
  required SelfInfo self,
  required Iterable<Contact> contacts,
  required Iterable<DiscoveredData> discovered,
  required Map<String, DateTime> heardTimes,
  required DateTime now,
}) {
  final nodes = <String, TakNode>{};
  bool placed(double? latitude, double? longitude) =>
      latitude != null &&
      longitude != null &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180 &&
      // 0,0 is what a radio with no position reports.
      (latitude != 0 || longitude != 0);
  bool recent(DateTime? heard) =>
      heard != null && now.difference(heard) <= takHeardWithin;
  if (placed(self.latitude, self.longitude)) {
    nodes[self.publicKey.hex] = (
      publicKey: self.publicKey.hex,
      name: self.name,
      type: NodeType.chat,
      latitude: self.latitude!,
      longitude: self.longitude!,
      heard: null,
    );
  }
  for (final c in contacts) {
    final heard = contactHeard(c, heardTimes[c.publicKey], now);
    if (!placed(c.latitude, c.longitude) || !recent(heard)) continue;
    nodes.putIfAbsent(
      c.publicKey,
      () => (
        publicKey: c.publicKey,
        name: c.name,
        type: NodeType.fromByte(c.type),
        latitude: c.latitude!,
        longitude: c.longitude!,
        heard: heard,
      ),
    );
  }
  for (final d in discovered) {
    final heard = DateTime.fromMillisecondsSinceEpoch(d.heardAt);
    if (!placed(d.latitude, d.longitude) || !recent(heard)) continue;
    nodes.putIfAbsent(
      d.publicKey,
      () => (
        publicKey: d.publicKey,
        name: d.name,
        type: NodeType.fromByte(d.type),
        latitude: d.latitude!,
        longitude: d.longitude!,
        heard: heard,
      ),
    );
  }
  return nodes.values.take(takMostSent).toList();
}

/// The event for [node] at [now].
String takEventFor(TakNode node, DateTime now) => cotEvent(
  nodeKey: node.publicKey,
  name: node.name,
  type: node.type,
  latitude: node.latitude,
  longitude: node.longitude,
  now: now,
  remarks: switch (node.heard) {
    null => '${takKindWord(node.type)}, this radio',
    final heard =>
      '${takKindWord(node.type)}, heard '
          '${timeAgo(heard.millisecondsSinceEpoch ~/ 1000, now)}',
  },
);

/// A UDP socket, as much of one as sharing needs. Tests replace it.
abstract interface class TakSocket {
  /// Sends each of [datagrams] on its own to [host] and [port]. Returns how
  /// many went out. Throws when the address can't be found.
  Future<int> send(List<List<int>> datagrams, String host, int port);

  /// What arrives, one datagram at a time.
  Stream<Uint8List> get datagrams;

  /// Also listens on [group]. Returns false where that doesn't work.
  bool join(String group);

  void close();
}

/// Opens a socket on [port]; 0 picks any free one.
typedef TakSocketOpener = Future<TakSocket> Function(int port);

/// The real thing.
final class UdpTakSocket implements TakSocket {
  UdpTakSocket._(this._socket);

  final RawDatagramSocket _socket;

  /// The port it is bound to.
  int get port => _socket.port;

  static Future<TakSocket> open(int port) async => UdpTakSocket._(
    await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
    ),
  );

  @override
  Future<int> send(List<List<int>> datagrams, String host, int port) async {
    final address =
        InternetAddress.tryParse(host) ??
        (await InternetAddress.lookup(
          host,
          type: InternetAddressType.IPv4,
        )).first;
    var sent = 0;
    for (final d in datagrams) {
      if (_socket.send(d, address, port) > 0) sent++;
    }
    return sent;
  }

  @override
  late final Stream<Uint8List> datagrams = _socket
      .where((event) => event == RawSocketEvent.read)
      .expand((_) sync* {
        // Everything that is waiting, so nothing is left behind.
        while (true) {
          final d = _socket.receive();
          if (d == null) break;
          yield d.data;
        }
      })
      .asBroadcastStream();

  @override
  bool join(String group) {
    try {
      _socket.joinMulticast(InternetAddress(group));
      return true;
    } on Object {
      return false;
    }
  }

  @override
  void close() => _socket.close();
}

final takSocketProvider = Provider<TakSocketOpener>((ref) => UdpTakSocket.open);

/// Starts something that calls back again and again. Tests replace it.
typedef TakTicker = Timer Function(Duration every, void Function() tick);

final takTickerProvider = Provider<TakTicker>(
  (ref) =>
      (every, tick) => Timer.periodic(every, (_) => tick()),
);

/// Calls back once after a wait. Tests replace it.
typedef TakDelay = Timer Function(Duration wait, void Function() then);

final takDelayProvider = Provider<TakDelay>((ref) => Timer.new);

/// Asks the phone to let group traffic through while [hold] is true.
/// Android drops it on Wi-Fi unless an app asks; other platforms need
/// nothing. Tests replace it.
typedef TakGroupLock = void Function(bool hold);

final takGroupLockProvider = Provider<TakGroupLock>(
  (ref) => (hold) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      const MethodChannel('notoryx/multicast')
          .invokeMethod<void>(hold ? 'hold' : 'release')
          .catchError((Object _) {
            // No handler here (tests): the group may stay silent.
          });
    } on Object {
      // No platform to ask.
    }
  },
);

/// How sending is going.
final class TakSendStatus {
  const TakSendStatus({this.running = false, this.sent, this.at, this.error});

  /// Whether positions are being sent now.
  final bool running;

  /// How many went out in the last round; null before the first.
  final int? sent;

  /// When the last round went out.
  final DateTime? at;

  /// Why the last round failed.
  final String? error;
}

class TakSendStatusNotifier extends Notifier<TakSendStatus> {
  @override
  TakSendStatus build() => const TakSendStatus();

  // ignore: use_setters_to_change_properties
  void set(TakSendStatus s) => state = s;
}

final takSendStatusProvider =
    NotifierProvider<TakSendStatusNotifier, TakSendStatus>(
      TakSendStatusNotifier.new,
    );

/// Sends the positions every [takSendEvery] while a radio is connected and
/// sharing is on.
final takFeedProvider = Provider<void>((ref) {
  final connection = ref.watch(connectionProvider);
  final config = ref.watch(takSettingsProvider).value;
  final status = ref.read(takSendStatusProvider.notifier);
  if (kIsWeb ||
      connection is! Connected ||
      config == null ||
      !config.enabled ||
      !config.canSend) {
    Future.microtask(() {
      if (ref.mounted) status.set(const TakSendStatus());
    });
    return;
  }
  final store = ref.read(storeProvider);
  final clock = ref.read(safetyClockProvider);
  final key = connection.radio.key;
  final host = config.host.trim();
  TakSocket? socket;
  Timer? timer;
  var closed = false;
  var busy = false;

  Future<void> round() async {
    final open = socket;
    if (closed || busy || open == null) return;
    busy = true;
    try {
      final now = clock();
      final nodes = takNodes(
        // The newest the radio said about itself, position included.
        self: connection.sync.radio?.self ?? connection.radio.self,
        contacts: await store.contacts(key),
        discovered: await store.watchDiscovered(key).first,
        heardTimes: await store.watchHeardTimes(key).first,
        now: now,
      );
      if (closed) return;
      final sent = await open.send(
        [for (final n in nodes) utf8.encode(takEventFor(n, now))],
        host,
        config.port,
      );
      if (closed) return;
      status.set(TakSendStatus(running: true, sent: sent, at: now));
    } on Object catch (e) {
      if (!closed) status.set(TakSendStatus(running: true, error: '$e'));
    } finally {
      busy = false;
    }
  }

  unawaited(() async {
    try {
      final opened = await ref.read(takSocketProvider)(0);
      if (closed) {
        opened.close();
        return;
      }
      socket = opened;
      status.set(const TakSendStatus(running: true));
      timer = ref.read(takTickerProvider)(takSendEvery, round);
      await round();
    } on Object catch (e) {
      if (closed) return;
      ref.read(connectionLogProvider).add('TAK: $e');
      status.set(TakSendStatus(running: true, error: '$e'));
    }
  }());
  ref.onDispose(() {
    closed = true;
    timer?.cancel();
    socket?.close();
  });
});

/// What listening for TAK positions has got.
final class TakHeard {
  const TakHeard({
    this.listening = false,
    this.contacts = const [],
    this.error,
    this.groupFailed = false,
  });

  /// Whether the socket is open.
  final bool listening;

  /// The positions that still count, in the order they first came.
  final List<TakContact> contacts;

  /// Why listening doesn't work.
  final String? error;

  /// Whether joining [takGroup] was wanted and didn't work.
  final bool groupFailed;
}

/// The positions TAK users sent, for the map.
class TakHeardNotifier extends Notifier<TakHeard> {
  final _byUid = <String, TakContact>{};

  /// The order each uid last arrived in: a higher number came later.
  final _arrived = <String, int>{};
  int _arrivals = 0;

  /// When the map last got the list, whether it has changed since, and the
  /// wait until it gets it again.
  DateTime? _published;
  bool _dirty = false;
  Timer? _later;

  @override
  TakHeard build() {
    ref.onDispose(() => _later?.cancel());
    return const TakHeard();
  }

  void _forget() {
    _byUid.clear();
    _arrived.clear();
    _later?.cancel();
    _later = null;
    _dirty = false;
    _published = null;
  }

  /// Listening started (or, with [error], couldn't).
  void started({String? error, bool groupFailed = false}) {
    _forget();
    state = TakHeard(
      listening: error == null,
      error: error,
      groupFailed: groupFailed,
    );
  }

  /// Listening stopped: what was heard is forgotten.
  void stopped() {
    _forget();
    state = const TakHeard();
  }

  /// Takes one datagram off the network at [now]. Anything that isn't a
  /// usable event from someone else is ignored.
  void take(List<int> datagram, DateTime now) {
    final contact = parseCotEvent(datagram, now: now);
    if (contact == null || isOwnTakUid(contact.uid)) return;
    if (_byUid[contact.uid] == contact) {
      // Nothing new to draw, but it is still there.
      _arrived[contact.uid] = _arrivals++;
      return;
    }
    if (!_byUid.containsKey(contact.uid) && _byUid.length >= takMostShown) {
      _dropStale(now);
      // Still full: the one not heard from for the longest makes room.
      // Going by what each claims would let a sender that claims long
      // push everyone else out.
      if (_byUid.length >= takMostShown) {
        final oldest = _arrived.entries.reduce(
          (a, b) => a.value <= b.value ? a : b,
        );
        _byUid.remove(oldest.key);
        _arrived.remove(oldest.key);
      }
    }
    _byUid[contact.uid] = contact;
    _arrived[contact.uid] = _arrivals++;
    _changed(now);
  }

  /// Forgets the positions that ran out by [now].
  void prune(DateTime now) {
    if (_dropStale(now)) _publish(now);
  }

  bool _dropStale(DateTime now) {
    final before = _byUid.length;
    _byUid.removeWhere((_, c) => !c.stale.isAfter(now));
    _arrived.removeWhere((uid, _) => !_byUid.containsKey(uid));
    return _byUid.length != before;
  }

  /// Hands the list to the map now when it hasn't had one for
  /// [takPublishEvery], and otherwise once that time is up.
  void _changed(DateTime now) {
    final last = _published;
    final since = last == null ? null : now.difference(last).abs();
    if (since == null || since >= takPublishEvery) return _publish(now);
    _dirty = true;
    _later ??= ref.read(takDelayProvider)(takPublishEvery - since, () {
      _later = null;
      if (_dirty) _publish(ref.read(safetyClockProvider)());
    });
  }

  void _publish(DateTime now) {
    _published = now;
    _dirty = false;
    state = TakHeard(
      listening: state.listening,
      contacts: List.unmodifiable(_byUid.values),
      error: state.error,
      groupFailed: state.groupFailed,
    );
  }
}

final takHeardProvider = NotifierProvider<TakHeardNotifier, TakHeard>(
  TakHeardNotifier.new,
);

/// Listens for positions from TAK while that is switched on. Needs no
/// radio. A port that can't be opened is reported, never thrown.
final takListenerProvider = Provider<void>((ref) {
  final wanted = ref.watch(
    takSettingsProvider.select((s) {
      final c = s.value;
      return c == null || !c.showOnMap
          ? null
          : (port: c.listenPort, group: c.joinGroup);
    }),
  );
  final heard = ref.read(takHeardProvider.notifier);
  if (kIsWeb || wanted == null || !takPortOk(wanted.port)) {
    Future.microtask(() {
      if (ref.mounted) heard.stopped();
    });
    return;
  }
  final clock = ref.read(safetyClockProvider);
  final groupLock = ref.read(takGroupLockProvider);
  TakSocket? socket;
  StreamSubscription<Uint8List>? sub;
  Timer? timer;
  var closed = false;
  unawaited(() async {
    try {
      final opened = await ref.read(takSocketProvider)(wanted.port);
      if (closed) {
        opened.close();
        return;
      }
      socket = opened;
      if (wanted.group) groupLock(true);
      final joined = !wanted.group || opened.join(takGroup);
      heard.started(groupFailed: !joined);
      sub = opened.datagrams.listen(
        (d) => heard.take(d, clock()),
        // A network hiccup: the next datagram is as good as this one.
        onError: (Object _) {},
      );
      timer = ref.read(takTickerProvider)(
        takSendEvery,
        () => heard.prune(clock()),
      );
    } on Object catch (e) {
      if (closed) return;
      ref.read(connectionLogProvider).add('TAK: $e');
      heard.started(error: '$e');
    }
  }());
  ref.onDispose(() {
    closed = true;
    timer?.cancel();
    unawaited(sub?.cancel());
    if (socket != null && wanted.group) groupLock(false);
    socket?.close();
  });
});

/// Runs both halves of sharing with TAK. The app keeps this alive.
final takRunnerProvider = Provider<void>((ref) {
  ref
    ..watch(takFeedProvider)
    ..watch(takListenerProvider);
});
