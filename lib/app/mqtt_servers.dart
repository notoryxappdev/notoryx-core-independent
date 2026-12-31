/// The MQTT servers the person set up: what is kept about each, which
/// addresses may be reached without encryption, and where it is all stored.
///
/// Passwords and signing keys are only ever in the system's secure storage;
/// everything else is one JSON setting.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backup.dart' show mqttWaitingPrefix;
import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'repeater_logins.dart' show LoginVault, loginVaultProvider;

/// The setting the one server of earlier versions was in.
const mqttSetting = 'mqtt_bridge';

/// The setting all servers are in.
const mqttServersSetting = 'mqtt_servers';

/// The most servers there can be.
const mqttMaxServers = 5;

/// The id of the first server, the only one that can also listen.
const mqttMainId = 'main';

/// How a server is signed in to.
enum MqttSignIn { none, password, token }

/// One server and everything chosen for it.
final class MqttServer {
  const MqttServer({
    required this.id,
    this.name = '',
    this.enabled = false,
    this.host = '',
    this.port = 8883,
    this.tls = true,
    this.clearTextOk = false,
    this.carriedOver = false,
    this.webSocket = false,
    this.path = '/mqtt',
    this.ownTopic,
    this.prefix = 'meshcore',
    this.region = '',
    this.share = false,
    this.shareDirect = false,
    this.shareOwn = false,
    this.listen = false,
    this.wifiOnly = false,
    this.signIn = MqttSignIn.none,
    this.username = '',
    this.separateKey = false,
    this.clientId = '',
    this.revision = 0,
  });

  /// Restores a server from [toJson]. Null when [j] isn't one. Anything
  /// missing or odd falls back to the choice that shares least.
  static MqttServer? fromJson(Object? j) {
    if (j is! Map<String, Object?>) return null;
    final id = j['id'];
    if (id is! String || id.isEmpty) return null;
    String text(String key, String fallback) =>
        j[key] is String ? j[key]! as String : fallback;
    return MqttServer(
      id: id,
      name: text('name', ''),
      enabled: j['enabled'] == true,
      host: text('host', ''),
      port: j['port'] is int ? j['port']! as int : 8883,
      tls: j['tls'] != false,
      clearTextOk: j['clearTextOk'] == true,
      carriedOver: j['carriedOver'] == true,
      webSocket: j['webSocket'] == true,
      path: text('path', '/mqtt'),
      ownTopic: j['ownTopic'] is String ? j['ownTopic']! as String : null,
      prefix: text('prefix', 'meshcore'),
      region: text('region', ''),
      share: j['share'] == true,
      shareDirect: j['shareDirect'] == true,
      shareOwn: j['shareOwn'] == true,
      listen: j['listen'] == true,
      wifiOnly: j['wifiOnly'] == true,
      signIn: MqttSignIn.values.asNameMap()[j['signIn']] ?? MqttSignIn.none,
      username: text('username', ''),
      separateKey: j['separateKey'] == true,
      clientId: text('clientId', ''),
      revision: j['revision'] is int ? j['revision']! as int : 0,
    );
  }

  /// The one server of earlier versions, from its setting [raw]. It goes on
  /// exactly as it was: same address, topic and message format, and still
  /// everything the radio hears. Null when none was set up.
  static MqttServer? fromEarlier(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      final host = ((j['host'] as String?) ?? '').trim();
      if (host.isEmpty) return null;
      final username = (j['username'] as String?) ?? '';
      final topic = (j['topic'] as String?) ?? '';
      return MqttServer(
        id: mqttMainId,
        name: host,
        enabled: j['enabled'] == true,
        host: host,
        port: (j['port'] as int?) ?? 1883,
        tls: j['tls'] == true,
        carriedOver: true,
        ownTopic: topic.isEmpty ? earlierTopic : topic,
        share: true,
        shareDirect: true,
        shareOwn: true,
        // It sent a password even with no user name.
        signIn: MqttSignIn.password,
        username: username,
        clientId: '',
      );
    } on Object {
      return null;
    }
  }

  /// The topic earlier versions sent to unless told otherwise.
  static const earlierTopic = 'notoryx/{radio}/packets';

  final String id;

  /// What the person calls it.
  final String name;

  /// Whether the person wants to be connected.
  final bool enabled;
  final String host;
  final int port;
  final bool tls;

  /// Whether the person agreed to no encryption, for a server at home.
  final bool clearTextOk;

  /// Set up in an earlier version and not changed since. Such a server may
  /// still be reached without encryption wherever it is, as before, until
  /// its settings are saved again.
  final bool carriedOver;
  final bool webSocket;

  /// The path for a WebSocket.
  final String path;

  /// The topic and message format of earlier versions, with `{radio}` for
  /// the radio's key. Null for the usual topics.
  final String? ownTopic;
  final String prefix;

  /// The region's short code, in capitals.
  final String region;

  /// Whether packets the radio hears are sent to this server.
  final bool share;

  /// Whether that includes direct messages, logins and their paths.
  final bool shareDirect;

  /// Whether that includes the person's own messages and adverts.
  final bool shareOwn;

  /// Whether packets others share are taken in. Only the first server can.
  final bool listen;
  final bool wifiOnly;
  final MqttSignIn signIn;
  final String username;

  /// Whether packets are sent under a key made on this phone instead of the
  /// radio's.
  final bool separateKey;

  /// What this app calls itself to the server.
  final String clientId;

  /// Goes up with every save, so that a new password alone also counts as
  /// a change.
  final int revision;

  /// Whether this server can listen at all: only the first one, only with the
  /// usual topics, and not over a WebSocket. There a message is only seen
  /// once all of it is in memory, so a stranger could fill that up.
  bool get canListen => id == mqttMainId && ownTopic == null && !webSocket;

  bool get listens => canListen && listen;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'host': host,
    'port': port,
    'tls': tls,
    'clearTextOk': clearTextOk,
    'carriedOver': carriedOver,
    'webSocket': webSocket,
    'path': path,
    'ownTopic': ?ownTopic,
    'prefix': prefix,
    'region': region,
    'share': share,
    'shareDirect': shareDirect,
    'shareOwn': shareOwn,
    'listen': listen,
    'wifiOnly': wifiOnly,
    'signIn': signIn.name,
    'username': username,
    'separateKey': separateKey,
    'clientId': clientId,
    'revision': revision,
  };

  MqttServer copyWith({
    bool? enabled,
    bool? wifiOnly,
    bool? carriedOver,
    String? clientId,
    int? revision,
  }) => MqttServer.fromJson({
    ...toJson(),
    'enabled': ?enabled,
    'wifiOnly': ?wifiOnly,
    'carriedOver': ?carriedOver,
    'clientId': ?clientId,
    'revision': ?revision,
  })!;

  @override
  bool operator ==(Object other) =>
      other is MqttServer && jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode => Object.hash(id, revision, enabled, host);
}

/// What a password is for.
typedef MqttTarget = ({String host, int port, String user});

/// Where [s] signs in, and as whom.
MqttTarget mqttTarget(MqttServer s) =>
    (host: s.host.trim().toLowerCase(), port: s.port, user: s.username);

/// What is wrong with a server's settings.
enum MqttFault {
  host,
  port,
  path,
  prefix,
  region,
  topic,
  username,

  /// No encryption to somewhere that isn't on the local network.
  clearText,

  /// No encryption at home, without the person having agreed to it.
  clearTextNotAgreed,
}

/// Everything wrong with [s]. Empty when it can be used.
Set<MqttFault> mqttFaults(MqttServer s) => {
  if (!mqttHostOk(s.host)) MqttFault.host,
  if (s.port < 1 || s.port > 65535) MqttFault.port,
  if (s.webSocket &&
      (!s.path.startsWith('/') || RegExp(r'[#?\s]').hasMatch(s.path)))
    MqttFault.path,
  if (s.ownTopic case final topic?)
    if (topic.isEmpty || RegExp(r'[+#\x00]').hasMatch(topic)) MqttFault.topic,
  if (s.ownTopic == null) ...{
    if (s.prefix.isEmpty ||
        s.prefix.startsWith('/') ||
        s.prefix.endsWith('/') ||
        RegExp(r'[+#\s\x00]').hasMatch(s.prefix))
      MqttFault.prefix,
    if (s.region.isEmpty
        ? s.share
        : !RegExp(r'^[A-Z0-9]{2,8}$').hasMatch(s.region))
      MqttFault.region,
  },
  if (s.signIn == MqttSignIn.password && s.username.isEmpty && !s.carriedOver)
    MqttFault.username,
  if (!s.tls && !s.carriedOver && !isLocalHost(s.host))
    MqttFault.clearText
  else if (!s.tls && !s.carriedOver && !s.clearTextOk)
    MqttFault.clearTextNotAgreed,
};

/// An IPv6 address without the brackets it may be written in.
String bareHost(String host) => host.startsWith('[') && host.endsWith(']')
    ? host.substring(1, host.length - 1)
    : host;

/// Whether [host] is a name or an address and nothing more: no scheme, port,
/// path or sign-in.
bool mqttHostOk(String host) {
  final h = bareHost(host);
  if (h.isEmpty || h.length > 253) return false;
  if (InternetAddress.tryParse(h) != null) return true;
  return !RegExp(r'[\s/@:?#\\\[\]]').hasMatch(h);
}

/// Whether [host] is this device or something on the network it is in: the
/// only places that may be reached without encryption. A name has to end in
/// `.local`, and what it stands for is checked again when connecting.
bool isLocalHost(String host) {
  final h = bareHost(host).toLowerCase();
  if (h == 'localhost' || (h.endsWith('.local') && h.length > 6)) return true;
  final address = InternetAddress.tryParse(h);
  return address != null && isLocalAddress(address);
}

/// Whether [address] can't be reached from the internet.
bool isLocalAddress(InternetAddress address) {
  if (address.isLoopback) return true;
  var b = address.rawAddress;
  if (b.length == 16) {
    // An IPv4 address written as an IPv6 one counts as the IPv4 one.
    final mapped =
        b.take(10).every((v) => v == 0) && b[10] == 0xFF && b[11] == 0xFF;
    if (!mapped) {
      return (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) || // link local
          (b[0] & 0xFE) == 0xFC; // private
    }
    b = b.sublist(12);
  }
  return switch ((b[0], b[1])) {
    (10 || 127, _) => true,
    (172, final second) => second >= 16 && second <= 31,
    (192, 168) || (169, 254) => true,
    _ => false,
  };
}

/// The servers in the settings [raw] ('' and the earlier one).
List<MqttServer> readMqttServers({String? servers, String? earlier}) {
  if (servers == null) return [?MqttServer.fromEarlier(earlier)];
  try {
    final list = jsonDecode(servers);
    if (list is! List<Object?>) return const [];
    final seen = <String>{};
    return [
      for (final j in list)
        if (MqttServer.fromJson(j) case final s? when seen.add(s.id)) s,
    ].take(mqttMaxServers).toList();
  } on FormatException {
    return const [];
  }
}

/// The servers as they are stored, the main one first.
final mqttServersProvider = StreamProvider<List<MqttServer>>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix('mqtt_')
      .map((s) => readMqttServers(servers: s['servers'], earlier: s['bridge']))
      .distinct(_same),
);

bool _same(List<MqttServer> a, List<MqttServer> b) =>
    a.length == b.length &&
    [for (final (i, s) in a.indexed) s == b[i]].every((v) => v);

final mqttServerEditorProvider = Provider<MqttServerEditor>(
  MqttServerEditor.new,
);

/// Changes the servers, and keeps their secrets.
class MqttServerEditor {
  MqttServerEditor(this._ref);

  final Ref _ref;

  MeshStore get _store => _ref.read(storeProvider);
  LoginVault get _vault => _ref.read(loginVaultProvider);

  // The first server's password stays where earlier versions put it.
  static String _passwordName(String id) =>
      id == mqttMainId ? 'notoryx_mqtt_password' : 'notoryx_mqtt_password_$id';
  static String _keyName(String id) => 'notoryx_mqtt_key_$id';

  /// What goes before the packets waiting for a server, in the settings.
  static String waitingPrefix(String id) => '$mqttWaitingPrefix$id:';

  /// An id no server has yet: the main one if that is free.
  static String newId(List<MqttServer> now) =>
      now.any((s) => s.id == mqttMainId) ? _randomHex(4) : mqttMainId;

  static String _randomHex(int bytes) {
    final random = Random.secure();
    return toHex([for (var i = 0; i < bytes; i++) random.nextInt(256)]);
  }

  Future<void> _change(
    List<MqttServer> Function(List<MqttServer> now) change,
  ) async {
    final earlier = await _store.setting(mqttSetting);
    await _store.changeSetting(mqttServersSetting, (now) {
      final next = change(readMqttServers(servers: now, earlier: earlier));
      return jsonEncode([
        for (final s in next)
          (s.clientId.isEmpty
                  ? s.copyWith(clientId: 'notoryx-${_randomHex(6)}')
                  : s)
              .toJson(),
      ]);
    });
    // From here on the list above counts.
    if (earlier != null) await _store.removeSetting(mqttSetting);
  }

  /// Adds or changes [server], and its [password] when given: an empty one
  /// takes the kept one away, null leaves it if it is for the same address
  /// and user name. False when this device can't keep the password securely,
  /// so it wasn't kept.
  Future<bool> save(MqttServer server, {String? password}) async {
    var kept = true;
    await bindEarlierPassword();
    try {
      if (password == null) {
        final target = await passwordTarget(server.id);
        if (target != null && target != mqttTarget(server)) {
          await _vault.delete(_passwordName(server.id));
        }
      } else if (password.isEmpty) {
        await _vault.delete(_passwordName(server.id));
      } else {
        await _writePassword(server, password);
      }
    } on Object {
      kept = (password ?? '').isEmpty;
    }
    await _change((now) {
      final at = now.indexWhere((s) => s.id == server.id);
      final next = server.copyWith(
        carriedOver: false,
        revision: (at < 0 ? 0 : now[at].revision) + 1,
        // A server that knew the radio's key by this name mustn't find out
        // whose the separate key is, or the other way round.
        clientId: at < 0
            ? null
            : now[at].separateKey == server.separateKey
            ? now[at].clientId
            : '',
      );
      if (at < 0) {
        return now.length >= mqttMaxServers ? now : [...now, next];
      }
      return [...now]..[at] = next;
    });
    return kept;
  }

  /// Switches [id] on or off. Off also forgets the packets waiting for it.
  Future<void> setEnabled(String id, {required bool on}) async {
    await _change(
      (now) => [for (final s in now) s.id == id ? s.copyWith(enabled: on) : s],
    );
    if (!on) await forgetWaiting(id);
  }

  Future<void> setWifiOnly(String id, {required bool on}) => _change(
    (now) => [for (final s in now) s.id == id ? s.copyWith(wifiOnly: on) : s],
  );

  /// Forgets [id] with its password, its key and what waits for it.
  Future<void> remove(String id) async {
    await _change(
      (now) => [
        for (final s in now)
          if (s.id != id) s,
      ],
    );
    await forgetWaiting(id);
    for (final name in [_passwordName(id), _keyName(id)]) {
      try {
        await _vault.delete(name);
      } on Object {
        // No secure storage here, so nothing was in it.
      }
    }
  }

  /// Forgets the packets waiting for [id].
  Future<void> forgetWaiting(String id) async {
    final prefix = waitingPrefix(id);
    final waiting = await _store.watchSettingsWithPrefix(prefix).first;
    for (final key in waiting.keys) {
      await _store.removeSetting('$prefix$key');
    }
  }

  Future<void> _writePassword(MqttServer s, String password) {
    final (:host, :port, :user) = mqttTarget(s);
    return _vault.write(
      _passwordName(s.id),
      jsonEncode({
        'host': host,
        'port': port,
        'user': user,
        'password': password,
      }),
    );
  }

  /// What is kept for [id]. An earlier version kept the password alone, so
  /// that one comes without what it is for.
  Future<({MqttTarget? target, String password})?> _kept(String id) async {
    final name = _passwordName(id);
    final raw = (await _vault.readAll(name))[name];
    if (raw == null || raw.isEmpty) return null;
    try {
      if (jsonDecode(raw) case {
        'host': final String host,
        'port': final int port,
        'user': final String user,
        'password': final String password,
      }) {
        return (
          target: (host: host, port: port, user: user),
          password: password,
        );
      }
    } on FormatException {
      // The password itself.
    }
    return (target: null, password: raw);
  }

  /// The password kept for [server], or null. One that was entered for
  /// another address or user name is never given out: a restored backup can
  /// bring back other settings than the password belongs to.
  Future<String?> password(MqttServer server) async {
    await bindEarlierPassword();
    final kept = await _kept(server.id);
    return kept?.target == mqttTarget(server) ? kept!.password : null;
  }

  /// What the password kept for [id] is for. Null when there is none.
  Future<MqttTarget?> passwordTarget(String id) async {
    try {
      await bindEarlierPassword();
      return (await _kept(id))?.target;
    } on Object {
      return null;
    }
  }

  /// Notes which server a password from an earlier version is for: the one
  /// that version had. Do this before that server's settings change. Without
  /// such a server the password belongs to nothing any more and goes.
  Future<void> bindEarlierPassword() async {
    try {
      final kept = await _kept(mqttMainId);
      if (kept == null || kept.target != null) return;
      final server = readMqttServers(
        servers: await _store.setting(mqttServersSetting),
        earlier: await _store.setting(mqttSetting),
      ).where((s) => s.id == mqttMainId && s.carriedOver).firstOrNull;
      await (server == null
          ? _vault.delete(_passwordName(mqttMainId))
          : _writePassword(server, kept.password));
    } on Object {
      // No secure storage here, so nothing is in it.
    }
  }

  /// The separate key's 32 secret bytes for [id], made now if there are
  /// none. Throws where there is no secure storage to keep them in: the
  /// radio's own key is never used in its place.
  Future<List<int>> keySeed(String id) async {
    final name = _keyName(id);
    final kept = (await _vault.readAll(name))[name];
    if (kept != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(kept)) {
      return fromHex(kept);
    }
    final made = _randomHex(32);
    await _vault.write(name, made);
    return fromHex(made);
  }
}
