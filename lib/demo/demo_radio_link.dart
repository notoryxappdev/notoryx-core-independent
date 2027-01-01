/// A pretend radio with a small pretend mesh around it, for looking around
/// the app without any hardware. It sits where a Bluetooth, USB or Wi-Fi
/// link would, so the rest of the app works as usual. Nothing is sent
/// anywhere: every answer is made up right here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;

import '../radio/protocol/bytes.dart';
import '../radio/radio.dart';
import 'demo_mesh.dart';

/// A contact as the radio keeps it.
class _Contact {
  _Contact({
    required this.key,
    required this.type,
    required this.name,
    required this.modified,
    this.flags = 0,
    this.pathLength = pathUnknown,
    List<int> path = const [],
    this.lastAdvert = 0,
    this.latitude = 0,
    this.longitude = 0,
  }) : path = [...path];

  final Uint8List key;
  int type;
  String name;
  int flags;
  int pathLength;
  List<int> path;
  int lastAdvert;

  // Millionths of a degree.
  int latitude;
  int longitude;
  int modified;

  Uint8List frame(int code) {
    final way = Uint8List(maxPathSize)..setRange(0, path.length, path);
    return (FrameWriter()
          ..u8(code)
          ..bytes(key)
          ..u8(type)
          ..u8(flags)
          ..u8(pathLength)
          ..bytes(way)
          ..fixedString(name, 32)
          ..u32(lastAdvert)
          ..i32(latitude)
          ..i32(longitude)
          ..u32(modified))
        .toBytes();
  }
}

/// How often something happens on the demo mesh by itself.
const demoChatterEvery = Duration(seconds: 15);

final class DemoRadioLink implements RadioLink {
  DemoRadioLink({DateTime Function()? now, int seed = 7})
    : _now = now ?? DateTime.now,
      _random = math.Random(seed) {
    _started = _now();
    _fill();
    _chatter = Timer.periodic(demoChatterEvery, (_) => _somethingHappens());
  }

  /// The name the demo radio starts with.
  static const radioName = 'Demo Radio';

  static const _slots = 8;
  static const _maxContacts = 100;
  static const _firmware = 'v1.18.0-demo';

  final DateTime Function() _now;
  final math.Random _random;
  late final DateTime _started;
  late final Timer _chatter;
  final _timers = <Timer>{};
  final _frames = StreamController<Uint8List>();
  final _done = Completer<void>();

  final _nodes = demoNodes();
  final _contacts = <_Contact>[];
  final _queue = <Uint8List>[];
  final _channels = <int, (String, Uint8List)>{
    0: ('Demo channel', demoChannelSecret),
  };
  final _self = demoKey(radioName);

  // The radio's settings.
  String _name = radioName;
  int _latitude = (demoLatitude * 1e6).round();
  int _longitude = (demoLongitude * 1e6).round();
  int _frequencyKhz = 910525;
  int _bandwidthHz = 62500;
  int _spreadingFactor = 7;
  int _codingRate = 5;
  int _txPower = 20;
  bool _manualAdd = false;
  int _telemetry = 0;
  int _locationPolicy = 0;
  int _multiAcks = 0;
  int _autoAddFlags = 0;
  int _autoAddHops = 0;
  int _pathHashMode = 0;
  bool _repeats = false;
  bool _buzzer = false;
  String _gps = '0';

  // What it counted since it started.
  int _airMs = 0;
  int _heardMs = 0;
  int _heard = 0;
  int _sent = 0;
  int _lastRssi = -84;
  int _lastSnr4 = 34; // quarter dB

  int _tag = 1;
  int _turn = 0;
  final _toSign = BytesBuilder();

  /// What was set on each repeater's command line, by its key.
  final _remote = <String, Map<String, String>>{};

  @override
  Stream<Uint8List> get frames => _frames.stream;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> send(Uint8List frame) async {
    if (_done.isCompleted) throw const LinkClosedException();
    if (frame.isEmpty) return;
    // Answered a moment later, like a real radio.
    scheduleMicrotask(() {
      if (_done.isCompleted) return;
      List<List<int>> replies;
      try {
        replies = _answer(frame);
      } on FormatException {
        replies = [_error(RadioErrorCode.illegalArgument)];
      }
      replies.forEach(_emit);
    });
  }

  @override
  Future<void> close() async {
    if (_done.isCompleted) return;
    _chatter.cancel();
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    _done.complete();
    unawaited(_frames.close());
  }

  void _emit(List<int> frame) {
    if (!_done.isCompleted) _frames.add(Uint8List.fromList(frame));
  }

  void _later(int ms, void Function() work) {
    late final Timer timer;
    timer = Timer(Duration(milliseconds: ms), () {
      _timers.remove(timer);
      if (!_done.isCompleted) work();
    });
    _timers.add(timer);
  }

  int get _seconds => _now().millisecondsSinceEpoch ~/ 1000;

  int _next() => _tag++;

  // Set up

  void _fill() {
    final now = _seconds;
    for (final (i, node) in _nodes.indexed) {
      _contacts.add(
        _Contact(
          key: node.publicKey,
          type: node.type.value,
          name: node.name,
          pathLength: node.via.length,
          path: _way(node),
          lastAdvert: now - 120 - i * 340,
          latitude: (node.latitude * 1e6).round(),
          longitude: (node.longitude * 1e6).round(),
          modified: now - 1000 + i,
        ),
      );
    }
    _queuePost(_node('Robin (demo)'), 'Hello from the demo mesh.', now - 3600);
    _queuePost(
      _node('Sam (demo)'),
      'Hi Robin, you come in loud and clear.',
      now - 3480,
    );
    _queueDirect(
      _node('Sam (demo)'),
      'Welcome to the demo. I am made up, but you can write to me.',
      now - 900,
    );
  }

  DemoNode _node(String name) => _nodes.firstWhere((n) => n.name == name);

  /// One byte IDs of the repeaters on the way to [node].
  List<int> _way(DemoNode node) => [
    for (final name in node.via) _node(name).publicKey.first,
  ];

  /// How well something from [node] comes in: signal in quarter dB and
  /// strength in dBm.
  (int, int) _signal(DemoNode node) {
    final base = node.via.isEmpty ? 38 : 26;
    final snr4 = base + _random.nextInt(9) - 4;
    return (snr4, -88 + node.via.length * -4 + _random.nextInt(7));
  }

  // Things heard

  void _hear(Uint8List packet, (int, int) signal) {
    _heard++;
    _heardMs += 90 + packet.length * 4;
    _lastSnr4 = signal.$1;
    _lastRssi = signal.$2;
    _emit([PushCode.rxLog, signal.$1 & 0xFF, signal.$2 & 0xFF, ...packet]);
  }

  void _somethingHappens() {
    final turn = _turn++;
    // One in three turns someone writes, for as long as there is something
    // left to say. Otherwise a node says that it is there.
    if (turn % 3 == 1) {
      final said = turn ~/ 3;
      final lines = [
        for (var i = 0; i < 3; i++)
          for (final n in _nodes)
            if (i < n.says.length) (n, n.says[i]),
      ];
      if (said < lines.length) {
        final (node, text) = lines[said];
        _post(node, text);
        return;
      }
    }
    _advertise(_nodes[turn % _nodes.length]);
  }

  void _advertise(DemoNode node) {
    final at = _seconds;
    _hear(
      demoAdvert(
        key: node.privateKey,
        name: node.name,
        type: node.type,
        at: at,
        latitude: node.latitude,
        longitude: node.longitude,
        // The nearest to the node passes it on first.
        path: _way(node).reversed.toList(),
      ),
      _signal(node),
    );
    final known = _find(node.publicKey);
    if (known != null) {
      known
        ..lastAdvert = at
        ..modified = at;
      _emit([PushCode.advert, ...node.publicKey]);
    } else {
      // Removed by the person: heard, but not added again.
      _emit(
        _Contact(
          key: node.publicKey,
          type: node.type.value,
          name: node.name,
          lastAdvert: at,
          latitude: (node.latitude * 1e6).round(),
          longitude: (node.longitude * 1e6).round(),
          modified: at,
        ).frame(PushCode.newAdvert),
      );
    }
  }

  void _post(DemoNode node, String text) {
    final channel = _channels[0];
    if (channel == null || !_same(channel.$2, demoChannelSecret)) return;
    final at = _seconds;
    _hear(
      demoPost(
        text: '${node.name}: $text',
        secret: demoChannelSecret,
        at: at,
        path: _way(node).reversed.toList(),
      ),
      _signal(node),
    );
    _queuePost(node, text, at);
    _emit([PushCode.messagesWaiting]);
  }

  void _queuePost(DemoNode node, String text, int at) => _queue.add(
    (FrameWriter()
          ..u8(ResponseCode.channelMessageV3)
          ..i8(_signal(node).$1)
          ..bytes(const [0, 0, 0]) // reserved, then the slot
          ..u8(node.via.length)
          ..u8(TextType.plain.value)
          ..u32(at)
          ..string('${node.name}: $text'))
        .toBytes(),
  );

  void _queueDirect(
    DemoNode node,
    String text,
    int at, {
    TextType type = TextType.plain,
    List<int> signer = const [],
  }) => _queue.add(
    (FrameWriter()
          ..u8(ResponseCode.contactMessageV3)
          ..i8(_signal(node).$1)
          ..bytes(const [0, 0])
          ..bytes(node.publicKey.sublist(0, 6))
          ..u8(pathUnknown)
          ..u8(type.value)
          ..u32(at)
          ..bytes(signer)
          ..string(text))
        .toBytes(),
  );

  // Answers

  static List<int> _error(RadioErrorCode code) => [
    ResponseCode.error,
    code.value,
  ];

  static const _ok = [ResponseCode.ok];

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  _Contact? _find(List<int> key) =>
      _contacts.where((c) => _same(c.key, key)).firstOrNull;

  /// The contact whose key starts with [prefix].
  _Contact? _byPrefix(List<int> prefix) => _contacts
      .where((c) => _same(c.key.sublist(0, prefix.length), prefix))
      .firstOrNull;

  /// The demo node behind a contact, or null for one the person added.
  DemoNode? _behind(List<int> key) =>
      _nodes.where((n) => _same(n.publicKey, key)).firstOrNull;

  List<int> _sentReply(int tag, {bool flooded = false, int wait = 4000}) =>
      (FrameWriter()
            ..u8(ResponseCode.sent)
            ..u8(flooded ? 1 : 0)
            ..u32(tag)
            ..u32(wait))
          .toBytes();

  List<List<int>> _answer(Uint8List frame) {
    final r = FrameReader(frame)..skip(1);
    switch (frame[0]) {
      case CommandCode.appStart:
        return [_selfInfo()];
      case CommandCode.deviceQuery:
        return [_deviceInfo()];
      case CommandCode.setDeviceTime:
        return [_ok];
      case CommandCode.getDeviceTime:
        return [
          (FrameWriter()
                ..u8(ResponseCode.currentTime)
                ..u32(_seconds))
              .toBytes(),
        ];
      case CommandCode.getContacts:
        return _listContacts(r.remaining >= 4 ? r.u32() : 0);
      case CommandCode.getChannel:
        return [_channel(r.u8())];
      case CommandCode.setChannel:
        return [_setChannel(r)];
      case CommandCode.syncNextMessage:
        return [
          _queue.isEmpty
              ? const [ResponseCode.noMoreMessages]
              : _queue.removeAt(0),
        ];
      case CommandCode.sendTextMessage:
        return _text(r);
      case CommandCode.sendChannelText:
        return [_channelText(r)];
      case CommandCode.sendSelfAdvert:
        _countSent(130);
        return [_ok];
      case CommandCode.setAdvertName:
        _name = r.rest();
        return [_ok];
      case CommandCode.setAdvertLatLon:
        _latitude = r.i32();
        _longitude = r.i32();
        return [_ok];
      case CommandCode.setRadioParams:
        return [_setRadio(r)];
      case CommandCode.setTxPower:
        final dbm = r.i8();
        if (dbm < -9 || dbm > 22) {
          return [_error(RadioErrorCode.illegalArgument)];
        }
        _txPower = dbm;
        return [_ok];
      case CommandCode.setOtherParams:
        _manualAdd = r.u8() == 1;
        _telemetry = r.u8();
        _locationPolicy = r.u8();
        _multiAcks = r.u8();
        return [_ok];
      case CommandCode.getAutoAddConfig:
        return [
          [ResponseCode.autoAddConfig, _autoAddFlags, _autoAddHops],
        ];
      case CommandCode.setAutoAddConfig:
        _autoAddFlags = r.u8();
        _autoAddHops = r.u8();
        return [_ok];
      case CommandCode.addUpdateContact:
        return [_addContact(r)];
      case CommandCode.importContact:
        return [_importContact(r.restBytes())];
      case CommandCode.removeContact:
        final contact = _find(r.bytes(publicKeySize));
        return [
          contact != null && _contacts.remove(contact)
              ? _ok
              : _error(RadioErrorCode.notFound),
        ];
      case CommandCode.resetPath:
        final contact = _find(r.bytes(publicKeySize));
        if (contact == null) return [_error(RadioErrorCode.notFound)];
        contact
          ..pathLength = pathUnknown
          ..path = []
          ..modified = _seconds;
        return [_ok];
      case CommandCode.shareContact:
        return [
          _find(r.bytes(publicKeySize)) == null
              ? _error(RadioErrorCode.notFound)
              : _ok,
        ];
      case CommandCode.exportContact:
        return [_exportContact(r.restBytes())];
      case CommandCode.getBatteryAndStorage:
        return [
          (FrameWriter()
                ..u8(ResponseCode.batteryAndStorage)
                ..bytes(_u16(_millivolts))
                ..u32(64)
                ..u32(1024))
              .toBytes(),
        ];
      case CommandCode.getStats:
        return [_stats(r.u8())];
      case CommandCode.sendTelemetryRequest:
        return _telemetryFor(r.restBytes());
      case CommandCode.sendLogin:
        return _login(r.bytes(publicKeySize));
      case CommandCode.sendStatusRequest:
        return _status(r.bytes(publicKeySize));
      case CommandCode.hasConnection:
        return [
          _find(r.bytes(publicKeySize)) == null
              ? _error(RadioErrorCode.notFound)
              : _ok,
        ];
      case CommandCode.logout || CommandCode.setFloodScope:
        return [_ok];
      case CommandCode.sendChannelData:
        _countSent(120);
        return [_ok];
      case CommandCode.sendRawPacket:
        _countSent(r.remaining);
        return [_ok];
      case CommandCode.sendTracePath:
        return _trace(r);
      case CommandCode.sendControlData:
        return _discover(r.restBytes());
      case CommandCode.sendBinaryRequest || CommandCode.sendAnonRequest:
        final key = r.bytes(publicKeySize);
        return _request(
          key,
          r.restBytes(),
          anonymous: frame[0] == CommandCode.sendAnonRequest,
        );
      case CommandCode.sendPathDiscovery:
        r.skip(1);
        return _findPath(r.bytes(publicKeySize));
      case CommandCode.getCustomSettings:
        return [
          [ResponseCode.customSettings, ...ascii.encode('gps:$_gps')],
        ];
      case CommandCode.setCustomSetting:
        final text = r.rest();
        if (!text.startsWith('gps')) {
          return [_error(RadioErrorCode.illegalArgument)];
        }
        if (text.startsWith('gps:')) _gps = text.substring(4);
        return [_ok];
      case CommandCode.getRepeatFrequencies:
        return [
          (FrameWriter()
                ..u8(ResponseCode.repeatFrequencies)
                ..u32(918000)
                ..u32(918000))
              .toBytes(),
        ];
      case CommandCode.setPathHashMode:
        r.skip(1);
        final mode = r.u8();
        if (mode > 2) return [_error(RadioErrorCode.illegalArgument)];
        _pathHashMode = mode;
        return [_ok];
      case CommandCode.signStart:
        _toSign.clear();
        return [
          (FrameWriter()
                ..u8(ResponseCode.signStart)
                ..u8(0)
                ..u32(8192))
              .toBytes(),
        ];
      case CommandCode.signData:
        if (_toSign.length + r.remaining > 8192) {
          return [_error(RadioErrorCode.tableFull)];
        }
        _toSign.add(r.restBytes());
        return [_ok];
      case CommandCode.signFinish:
        return [
          [ResponseCode.signature, ...ed.sign(_self, _toSign.takeBytes())],
        ];
      case CommandCode.exportPrivateKey || CommandCode.importPrivateKey:
        // A pretend radio has no identity worth keeping.
        return [
          const [ResponseCode.disabled],
        ];
      case CommandCode.runCliCommand:
        return [
          [ResponseCode.cliReply, ...utf8.encode(_ownConsole(r.rest()))],
        ];
      case CommandCode.reboot:
        _later(50, () => unawaited(close()));
        return const [];
      default:
        return [_error(RadioErrorCode.unsupportedCommand)];
    }
  }

  static List<int> _u16(int v) => [v & 0xFF, (v >> 8) & 0xFF];

  /// A battery that slowly runs down, a bit more than one hour per 10 mV.
  int get _millivolts =>
      math.max(3500, 4020 - _now().difference(_started).inMinutes ~/ 7);

  void _countSent(int bytes) {
    _sent++;
    _airMs += 90 + bytes * 4;
  }

  Uint8List _selfInfo() =>
      (FrameWriter()
            ..u8(ResponseCode.selfInfo)
            ..u8(NodeType.chat.value)
            ..i8(_txPower)
            ..i8(22)
            ..bytes(demoPublic(_self))
            ..i32(_latitude)
            ..i32(_longitude)
            ..u8(_multiAcks)
            ..u8(_locationPolicy)
            ..u8(_telemetry)
            ..u8(_manualAdd ? 1 : 0)
            ..u32(_frequencyKhz)
            ..u32(_bandwidthHz)
            ..u8(_spreadingFactor)
            ..u8(_codingRate)
            ..string(_name))
          .toBytes();

  Uint8List _deviceInfo() =>
      (FrameWriter()
            ..u8(ResponseCode.deviceInfo)
            ..u8(14)
            ..u8(_maxContacts ~/ 2)
            ..u8(_slots)
            ..u32(0)
            ..fixedString('', 12)
            ..fixedString('Demo radio (not real)', 40)
            ..fixedString(_firmware, 20)
            ..u8(_repeats ? 1 : 0)
            ..u8(_pathHashMode))
          .toBytes();

  List<List<int>> _listContacts(int since) {
    final changed = [
      for (final c in _contacts)
        if (c.modified > since) c,
    ];
    final newest = _contacts.fold(0, (m, c) => math.max(m, c.modified));
    return [
      (FrameWriter()
            ..u8(ResponseCode.contactsStart)
            ..u32(_contacts.length))
          .toBytes(),
      for (final c in changed) c.frame(ResponseCode.contact),
      (FrameWriter()
            ..u8(ResponseCode.endOfContacts)
            ..u32(newest))
          .toBytes(),
    ];
  }

  List<int> _channel(int slot) {
    if (slot >= _slots) return _error(RadioErrorCode.notFound);
    final (name, secret) = _channels[slot] ?? ('', Uint8List(16));
    return (FrameWriter()
          ..u8(ResponseCode.channelInfo)
          ..u8(slot)
          ..fixedString(name, 32)
          ..bytes(secret))
        .toBytes();
  }

  List<int> _setChannel(FrameReader r) {
    final slot = r.u8();
    if (slot >= _slots) return _error(RadioErrorCode.notFound);
    final name = r.fixedString(32);
    final secret = Uint8List.fromList(r.bytes(16));
    if (name.isEmpty && secret.every((b) => b == 0)) {
      _channels.remove(slot);
    } else {
      _channels[slot] = (name, secret);
    }
    return _ok;
  }

  List<int> _setRadio(FrameReader r) {
    final khz = r.u32();
    final hz = r.u32();
    final sf = r.u8();
    final cr = r.u8();
    final repeat = r.remaining > 0 && r.u8() == 1;
    if (khz < 150000 ||
        khz > 2500000 ||
        hz < 7000 ||
        hz > 500000 ||
        sf < 5 ||
        sf > 12 ||
        cr < 5 ||
        cr > 8 ||
        repeat && khz != 918000) {
      return _error(RadioErrorCode.illegalArgument);
    }
    _frequencyKhz = khz;
    _bandwidthHz = hz;
    _spreadingFactor = sf;
    _codingRate = cr;
    _repeats = repeat;
    return _ok;
  }

  List<int> _addContact(FrameReader r) {
    final contact = _Contact(
      key: Uint8List.fromList(r.bytes(publicKeySize)),
      type: r.u8(),
      name: '',
      modified: 0,
      flags: r.u8(),
      pathLength: r.u8(),
      path: r.bytes(maxPathSize),
    );
    contact
      ..name = r.fixedString(32)
      ..lastAdvert = r.u32()
      ..latitude = r.i32()
      ..longitude = r.i32()
      ..modified = _seconds;
    return _keep(contact);
  }

  List<int> _keep(_Contact contact) {
    final at = _contacts.indexWhere((c) => _same(c.key, contact.key));
    if (at >= 0) {
      _contacts[at] = contact;
    } else if (_contacts.length >= _maxContacts) {
      return _error(RadioErrorCode.tableFull);
    } else {
      _contacts.add(contact);
    }
    return _ok;
  }

  List<int> _importContact(Uint8List packet) {
    if (packet.length < 2) return _error(RadioErrorCode.illegalArgument);
    final start = 2 + (packet[1] & 0x3F) * ((packet[1] >> 6) + 1);
    if (start > packet.length) return _error(RadioErrorCode.illegalArgument);
    final payload = packet.sublist(start);
    final advert = parseAdvertPayload(payload);
    if (advert == null || !advertSignatureValid(payload)) {
      return _error(RadioErrorCode.illegalArgument);
    }
    return _keep(
      _Contact(
        key: payload.sublist(0, publicKeySize),
        type: advert.type,
        name: advert.name ?? '',
        lastAdvert: advert.timestamp,
        latitude: ((advert.latitude ?? 0) * 1e6).round(),
        longitude: ((advert.longitude ?? 0) * 1e6).round(),
        modified: _seconds,
      ),
    );
  }

  List<int> _exportContact(Uint8List key) {
    final Uint8List packet;
    if (key.isEmpty) {
      packet = demoAdvert(
        key: _self,
        name: _name,
        type: NodeType.chat,
        at: _seconds,
      );
    } else {
      final node = _behind(key);
      if (node == null) return _error(RadioErrorCode.notFound);
      packet = demoAdvert(
        key: node.privateKey,
        name: node.name,
        type: node.type,
        at: _seconds,
        latitude: node.latitude,
        longitude: node.longitude,
      );
    }
    return [ResponseCode.exportedContact, ...packet];
  }

  // Messages

  List<List<int>> _text(FrameReader r) {
    final type = TextType.fromByte(r.u8());
    r.skip(1); // which try it is
    final at = r.u32();
    final contact = _byPrefix(r.bytes(6));
    final text = r.rest();
    if (contact == null) return [_error(RadioErrorCode.notFound)];
    _countSent(text.length + 30);
    final node = _behind(contact.key);
    if (type == TextType.cliData) {
      final reply = node == null ? null : _console(node, text);
      if (node != null && reply != null) {
        _later(400, () {
          _queueDirect(node, reply, _seconds, type: TextType.cliData);
          _emit([PushCode.messagesWaiting]);
        });
      }
      return [_sentReply(0)];
    }
    final ack = 0x0DE00000 + _next();
    final flooded = contact.pathLength == pathUnknown;
    // Someone the person added is not on this mesh, so nobody answers.
    if (node != null) {
      final trip = 500 + node.via.length * 400;
      _later(trip, () {
        if (flooded) {
          contact
            ..pathLength = node.via.length
            ..path = _way(node)
            ..modified = _seconds;
          _emit([PushCode.pathUpdated, ...contact.key]);
        }
        _emit(
          (FrameWriter()
                ..u8(PushCode.sendConfirmed)
                ..u32(ack)
                ..u32(trip))
              .toBytes(),
        );
      });
      if (node.type == NodeType.chat) {
        _later(trip + 2500, () {
          _queueDirect(node, _reply(), math.max(_seconds, at + 1));
          _emit([PushCode.messagesWaiting]);
        });
      }
    }
    return [_sentReply(ack, flooded: flooded)];
  }

  static const _answers = [
    'Got it. This is a demo reply.',
    'Loud and clear here. (demo reply)',
    'Thanks! Nobody real wrote this, by the way.',
  ];

  String _reply() => _answers[_next() % _answers.length];

  List<int> _channelText(FrameReader r) {
    r.skip(1); // always plain
    final slot = r.u8();
    final at = r.u32();
    final text = r.rest();
    final channel = _channels[slot];
    if (channel == null) return _error(RadioErrorCode.notFound);
    _countSent(text.length + _name.length + 20);
    // The repeaters pass it on, and the radio hears them do it.
    final ridge = _node('Ridge Relay');
    final lake = _node('Lake Tower');
    for (final (i, path) in [
      [ridge.publicKey.first],
      [ridge.publicKey.first, lake.publicKey.first],
    ].indexed) {
      _later(700 + i * 600, () {
        _hear(
          demoPost(
            text: '$_name: $text',
            secret: channel.$2,
            at: at,
            path: path,
          ),
          _signal(i == 0 ? ridge : lake),
        );
      });
    }
    if (slot == 0) {
      _later(4000, () => _post(_node('Robin (demo)'), _reply()));
    }
    return _ok;
  }

  // Figures

  List<int> _stats(int group) => switch (group) {
    StatsGroup.core =>
      (FrameWriter()
            ..u8(ResponseCode.stats)
            ..u8(group)
            ..bytes(_u16(_millivolts))
            ..u32(_now().difference(_started).inSeconds)
            ..bytes(_u16(0)) // errors
            ..u8(0)) // waiting to go out
          .toBytes(),
    StatsGroup.radio =>
      (FrameWriter()
            ..u8(ResponseCode.stats)
            ..u8(group)
            ..bytes(_u16(-114 + _random.nextInt(4)))
            ..i8(_lastRssi)
            ..i8(_lastSnr4)
            ..u32(_airMs ~/ 1000)
            ..u32(_heardMs ~/ 1000))
          .toBytes(),
    StatsGroup.packets =>
      (FrameWriter()
            ..u8(ResponseCode.stats)
            ..u8(group)
            ..u32(_heard)
            ..u32(_sent)
            ..u32(_sent) // flooded
            ..u32(0)
            ..u32(_heard)
            ..u32(0))
          .toBytes(),
    _ => _error(RadioErrorCode.illegalArgument),
  };

  static List<int> _volts(int channel, int millivolts) => [
    channel,
    LppKind.voltage.value,
    (millivolts ~/ 10) >> 8,
    (millivolts ~/ 10) & 0xFF,
  ];

  List<int> _readings(DemoNode node) {
    if (node.type != NodeType.sensor) return _volts(1, 3970);
    final tenths = 184 + _random.nextInt(6);
    return [
      ..._volts(1, 4050),
      2, LppKind.temperature.value, tenths >> 8, tenths & 0xFF, //
      2, LppKind.humidity.value, 96 + _random.nextInt(4),
    ];
  }

  List<List<int>> _telemetryFor(Uint8List asked) {
    // Three spare bytes, then the node; the radio itself without one.
    final key = asked.length > 3 ? asked.sublist(3) : Uint8List(0);
    List<int> push(List<int> from, List<int> data) => [
      PushCode.telemetryResponse,
      0,
      ...from.sublist(0, 6),
      ...data,
    ];
    if (key.isEmpty) {
      return [push(demoPublic(_self), _volts(1, _millivolts))];
    }
    if (_find(key) == null) return [_error(RadioErrorCode.notFound)];
    if (_behind(key) case final node?) {
      _later(700, () => _emit(push(key, _readings(node))));
    }
    return [_sentReply(_next())];
  }

  // Repeaters and rooms

  List<List<int>> _login(List<int> key) {
    if (_find(key) == null) return [_error(RadioErrorCode.notFound)];
    final node = _behind(key);
    if (node != null && node.type != NodeType.chat) {
      // Any password works: there is nothing here to protect.
      _later(600, () {
        _emit(
          (FrameWriter()
                ..u8(PushCode.loginSuccess)
                ..u8(1)
                ..bytes(key.sublist(0, 6))
                ..u32(_seconds)
                ..u8(3)
                ..u8(2))
              .toBytes(),
        );
        if (node.type == NodeType.room) {
          _queueDirect(
            node,
            'Welcome to the Hilltop Room of the demo mesh.',
            _seconds,
            type: TextType.signedPlain,
            signer: _node('Sam (demo)').publicKey.sublist(0, 4),
          );
          _emit([PushCode.messagesWaiting]);
        }
      });
    }
    return [_sentReply(_next())];
  }

  List<List<int>> _status(List<int> key) {
    if (_find(key) == null) return [_error(RadioErrorCode.notFound)];
    final node = _behind(key);
    if (node != null && node.type != NodeType.chat) {
      final up = _now().difference(_started).inSeconds + 412000;
      final heard = 5200 + _heard * 3;
      final sent = 2100 + _heard;
      final out = FrameWriter()
        ..u8(PushCode.statusResponse)
        ..u8(0)
        ..bytes(key.sublist(0, 6))
        ..bytes(_u16(4030))
        ..bytes(_u16(0)) // waiting to go out
        ..bytes(_u16(-113))
        ..bytes(_u16(-79))
        ..u32(heard)
        ..u32(sent)
        ..u32(sent ~/ 4)
        ..u32(up)
        ..u32(sent - 600)
        ..u32(600)
        ..u32(heard - 900)
        ..u32(900)
        ..bytes(_u16(0)) // errors
        ..bytes(_u16(33)) // quarter dB
        ..bytes(_u16(12))
        ..bytes(_u16(310));
      if (node.type == NodeType.room) {
        out
          ..bytes(_u16(4))
          ..bytes(_u16(9));
      } else {
        out
          ..u32(heard ~/ 4)
          ..u32(3);
      }
      final reply = out.toBytes();
      _later(600, () => _emit(reply));
    }
    return [_sentReply(_next())];
  }

  List<List<int>> _request(
    List<int> key,
    Uint8List data, {
    required bool anonymous,
  }) {
    if (!anonymous && _find(key) == null) {
      return [_error(RadioErrorCode.notFound)];
    }
    final node = _behind(key);
    final tag = _next();
    final answer = node == null || data.isEmpty
        ? null
        : anonymous
        ? _anonymousAnswer(node, data.first)
        : _answerFrom(node, data);
    if (answer != null) {
      _later(700, () {
        _emit(
          (FrameWriter()
                ..u8(PushCode.binaryResponse)
                ..u8(0)
                ..u32(tag)
                ..bytes(answer))
              .toBytes(),
        );
      });
    }
    return [_sentReply(tag)];
  }

  List<int>? _anonymousAnswer(DemoNode node, int type) =>
      node.type == NodeType.repeater && type == AnonRequestType.regions
      ? (FrameWriter()
              ..u32(_seconds)
              ..string('*,demo'))
            .toBytes()
      : null;

  /// Which nodes [node] hears directly.
  List<DemoNode> _around(DemoNode node) => [
    for (final n in _nodes)
      if (n != node &&
          (n.via.lastOrNull == node.name || node.via.lastOrNull == n.name))
        n,
  ];

  List<int>? _answerFrom(DemoNode node, Uint8List data) {
    if (node.type == NodeType.chat || node.type == NodeType.sensor) return null;
    switch (data.first) {
      case NodeRequestType.accessList:
        return [...demoPublic(_self).sublist(0, 6), 3];
      case NodeRequestType.ownerInfo:
        return utf8.encode('$_firmware\n${node.name}\nMade up for the demo');
      case NodeRequestType.neighbours when data.length >= 7:
        final all = _around(node);
        final offset = data[3] | data[4] << 8;
        final page = all.skip(offset).take(data[2]).toList();
        final out = FrameWriter()
          ..bytes(_u16(all.length))
          ..bytes(_u16(page.length));
        for (final (i, n) in page.indexed) {
          out
            ..bytes(n.publicKey.sublist(0, data[6].clamp(1, 32)))
            ..u32(95 + (offset + i) * 210)
            ..i8(30 - (offset + i) * 5);
        }
        return out.toBytes();
      default:
        return null; // a repeater stays silent too
    }
  }

  List<List<int>> _findPath(List<int> key) {
    if (_find(key) == null) return [_error(RadioErrorCode.notFound)];
    if (_behind(key) case final node?) {
      final way = _way(node);
      _later(900, () {
        _emit([
          PushCode.pathDiscovered,
          0,
          ...key.sublist(0, 6),
          way.length,
          ...way,
          way.length,
          ...way.reversed,
        ]);
      });
    }
    return [_sentReply(_next(), flooded: true)];
  }

  List<List<int>> _trace(FrameReader r) {
    final tag = r.u32();
    final auth = r.u32();
    final flags = r.u8();
    final hashes = r.restBytes();
    final width = 1 << (flags & 3);
    final hops = hashes.length ~/ width;
    _countSent(hashes.length + 12);
    // Only comes back when every hop is a repeater of this mesh.
    final known = [
      for (var i = 0; i < hops; i++)
        _nodes.any(
          (n) =>
              n.type == NodeType.repeater &&
              _same(
                n.publicKey.sublist(0, width),
                hashes.sublist(i * width, (i + 1) * width),
              ),
        ),
    ].every((k) => k);
    if (hops > 0 && known) {
      _later(400 + hops * 350, () {
        _emit(
          (FrameWriter()
                ..u8(PushCode.traceData)
                ..u8(0)
                ..u8(hashes.length)
                ..u8(flags)
                ..u32(tag)
                ..u32(auth)
                ..bytes(hashes)
                ..bytes([
                  for (var i = 0; i <= hops; i++) 22 + _random.nextInt(14),
                ]))
              .toBytes(),
        );
      });
    }
    return [_sentReply(tag)];
  }

  List<List<int>> _discover(Uint8List payload) {
    if (payload.length >= 6 && payload[0] & 0xF0 == 0x80) {
      for (final (i, name) in const ['Ridge Relay', 'Lake Tower'].indexed) {
        final node = _node(name);
        final (snr4, rssi) = _signal(node);
        _later(300 + i * 250, () {
          _emit([
            PushCode.controlData,
            snr4 & 0xFF,
            rssi & 0xFF,
            0,
            0x90 | NodeType.repeater.value,
            (snr4 - 6) & 0xFF,
            ...payload.sublist(2, 6),
            ...node.publicKey,
          ]);
        });
      }
    }
    return [_ok];
  }

  // Command lines

  String _ownConsole(String command) {
    final text = command.trim();
    switch (text) {
      case 'ver':
        return _firmware;
      case 'get name':
        return '> $_name';
      case 'get buzzer':
        return '> ${_buzzer ? 'on' : 'off'}';
      case 'set buzzer on' || 'set buzzer off':
        _buzzer = text.endsWith('on');
        return 'OK';
      default:
        return 'Unknown command';
    }
  }

  Map<String, String> _settings(DemoNode node) => _remote.putIfAbsent(
    node.name,
    () => {
      'name': node.name,
      'radio': '910.525,62.5,7,5',
      'tx': '22',
      'radio.rxgain': 'on',
      'lat': '${node.latitude}',
      'lon': '${node.longitude}',
      'repeat': 'on',
      'allow.read.only': 'off',
      'multi.acks': '0',
      'loop.detect': 'off',
      'dutycycle': '50',
      'af': '1',
      'advert.interval': '120',
      'flood.advert.interval': '12',
      'flood.max': '64',
      'owner.info': 'Made up for the demo',
      'path.hash.mode': '0',
      'txdelay': '0.5',
      'direct.txdelay': '0.2',
      'rxdelay': '0',
      'int.thresh': '0',
      'agc.reset.interval': '0',
    },
  );

  /// What [node] answers to [typed], or null for nothing.
  String? _console(DemoNode node, String typed) {
    if (node.type == NodeType.chat) return null;
    // Two letters and a bar in front come back in front of the answer.
    final tagged = typed.length > 3 && typed[2] == '|';
    final mark = tagged ? typed.substring(0, 3) : '';
    final command = (tagged ? typed.substring(3) : typed).trim();
    final settings = _settings(node);
    String answer() {
      if (command.startsWith('get ')) {
        final value = settings[command.substring(4).trim()];
        return value == null ? 'Unknown command' : '> $value';
      }
      if (command.startsWith('set ')) {
        final rest = command.substring(4);
        final space = rest.indexOf(' ');
        final key = space < 0 ? rest : rest.substring(0, space);
        if (space < 0) return 'Unknown command';
        if (key.endsWith('.password')) return 'OK';
        if (!settings.containsKey(key)) return 'Unknown command';
        settings[key] = rest.substring(space + 1);
        return 'OK';
      }
      if (command.startsWith('password ')) {
        return 'password now: ${command.substring(9)}';
      }
      if (command.startsWith('time ')) return 'OK - clock set';
      return switch (command) {
        'ver' => _firmware,
        'clock' => _clockText(_now().toUtc()),
        'advert' || 'advert.zerohop' => 'OK - Advert sent',
        'region' => '* F\n demo^ F',
        'region list allowed' => '*,demo',
        'region list denied' => '-none-',
        _ => 'Unknown command',
      };
    }

    if (command == 'reboot') return null;
    return '$mark${answer()}';
  }
}

/// [time] the way a repeater writes it.
String _clockText(DateTime time) {
  final clock = [time.hour, time.minute].map((n) => '$n'.padLeft(2, '0'));
  return '${clock.join(':')} - ${time.day}/${time.month}/${time.year} UTC';
}
