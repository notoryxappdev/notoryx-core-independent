// The real connection, against a tiny MQTT server on this machine's own
// loopback address. Nothing leaves the machine.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mqtt_bridge.dart';
import 'package:notoryx_core/app/mqtt_client.dart';

/// Understands just enough MQTT 3.1.1 to answer.
class _TinyServer {
  _TinyServer(this._listener, this._answer) {
    _listener.listen((socket) {
      callers++;
      _socket = socket;
      socket.listen(_take, onError: (Object _) {}, onDone: () => left = true);
    });
  }

  static Future<_TinyServer> start({int? answer = 0}) async => _TinyServer(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    answer,
  );

  final ServerSocket _listener;

  /// The return code for a connection, or null to never answer.
  final int? _answer;
  Socket? _socket;
  final _bytes = <int>[];

  /// How many connections were made.
  int callers = 0;

  /// Whether the other end has gone.
  bool left = false;

  /// Whole packets, by their first byte and content.
  final got = <(int, List<int>)>[];

  int get port => _listener.port;

  void _take(List<int> data) {
    _bytes.addAll(data);
    while (true) {
      var length = 0;
      var i = 1;
      for (var shift = 0; ; shift += 7) {
        if (i >= _bytes.length) return;
        length |= (_bytes[i] & 0x7F) << shift;
        if (_bytes[i++] & 0x80 == 0) break;
      }
      if (_bytes.length < i + length) return;
      final packet = (_bytes[0], _bytes.sublist(i, i + length));
      _bytes.removeRange(0, i + length);
      got.add(packet);
      switch (packet.$1 >> 4) {
        case 1:
          if (_answer case final answer?) _socket!.add([0x20, 2, 0, answer]);
        case 8:
          _socket!.add([0x90, 3, packet.$2[0], packet.$2[1], 0]);
      }
    }
  }

  void say(String topic, String text) {
    final t = utf8.encode(topic);
    final body = [t.length >> 8, t.length & 0xFF, ...t, ...utf8.encode(text)];
    _socket!.add([0x30, ..._length(body.length), ...body]);
  }

  static List<int> _length(int n) => [
    for (; n > 127; n >>= 7) (n & 0x7F) | 0x80,
    n,
  ];

  void raw(List<int> bytes) => _socket!.add(bytes);

  void hangUp() => _socket!.destroy();

  Future<void> close() async {
    _socket?.destroy();
    await _listener.close();
  }
}

MqttDial _dial(int port, {bool tls = false, String host = '127.0.0.1'}) =>
    MqttDial(
      server: MqttServer(
        id: 'main',
        host: host,
        port: port,
        tls: tls,
        clearTextOk: true,
      ),
      clientId: 'notoryx-1',
      username: 'sam',
      password: 'secret',
      will: (topic: 'a/status', message: 'gone'),
    );

Matcher _failsWith(MqttProblem problem) =>
    throwsA(isA<MqttFailure>().having((f) => f.problem, 'problem', problem));

void main() {
  Future<void> wait() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  test('connects, sends, listens and notices a lost connection', () async {
    final server = await _TinyServer.start();
    addTearDown(server.close);
    final sink = BrokerSink();
    addTearDown(sink.close);
    await sink.connect(_dial(server.port));
    final (_, hello) = server.got.single;
    final text = latin1.decode(hello);
    expect(text, startsWith('\x00\x04MQTT\x04'));
    for (final part in ['notoryx-1', 'a/status', 'gone', 'sam', 'secret']) {
      expect(text, contains(part));
    }
    // Clean session, will kept, user name and password.
    expect(hello[7], 0x80 | 0x40 | 0x20 | 0x04 | 0x02);
    expect(hello[8] << 8 | hello[9], 30);

    sink.publish('a/packets', 'é', retain: true);
    await wait();
    expect(server.got.last.$1, 0x31, reason: 'kept, sent once');
    expect(utf8.decode(server.got.last.$2.sublist(2)), 'a/packetsé');

    final heard = <String>[];
    sink.messages.listen(
      (m) => heard.add('${m.topic} ${utf8.decode(m.payload)}'),
    );
    sink.subscribe('b/+/packets');
    await wait();
    server.say('b/c/packets', 'hi');
    await wait();
    expect(heard, ['b/c/packets hi']);

    server.hangUp();
    await sink.lost.timeout(const Duration(seconds: 2));
  });

  test('a message that is far too long is skipped as it comes', () async {
    final server = await _TinyServer.start();
    addTearDown(server.close);
    final sink = BrokerSink();
    addTearDown(sink.close);
    await sink.connect(_dial(server.port));
    final heard = <(String, int)>[];
    sink.messages.listen((m) => heard.add((m.topic, m.payload.length)));
    sink.subscribe('b/+/packets');
    await wait();
    server
      ..say('b/c/packets', 'hi')
      ..say('b/c/packets', 'x' * 3000000)
      ..say('b/c/packets', 'y' * 4096)
      ..say('b/c/packets', 'z' * 6000)
      ..say('b/c/packets', 'still here');
    await wait();
    await wait();
    // An empty one stands for each that was skipped, as soon as that is known.
    expect(heard.where((m) => m.$1.isEmpty), [('', 0), ('', 0)]);
    expect(heard.where((m) => m.$1.isNotEmpty), [
      ('b/c/packets', 2),
      ('b/c/packets', 4096),
      ('b/c/packets', 10),
    ]);
    // The longest there can be, without an end.
    server.raw([0x30, 0xFF, 0xFF, 0xFF, 0x7F, 0, 3, 97, 47, 98]);
    for (var i = 0; i < 20; i++) {
      server.raw(List.filled(100000, 0x30));
    }
    await wait();
    expect(heard.length, 6);
    expect(heard.last, ('', 0));
    sink.publish('a/packets', 'on');
    await wait();
    expect(utf8.decode(server.got.last.$2.sublist(2)), 'a/packetson');
  });

  test('the buffer never holds more than one allowed message', () {
    final dropped = <bool>[];
    var nonsense = 0;
    BoundedBuffer make() => BoundedBuffer(
      most: 200,
      onTooLong: ({required published}) => dropped.add(published),
      onNonsense: () => nonsense++,
    );
    // Two good ones around a long one, cut in every way.
    final stream = [
      ...[0x30, 3, 1, 2, 3],
      ...[0x30, 0xAC, 0x02, ...List.filled(300, 9)],
      ...[0x90, 0x01, 7],
    ];
    for (final step in [1, 2, 3, 7, 50, 1000]) {
      dropped.clear();
      final buffer = make();
      for (var i = 0; i < stream.length; i += step) {
        buffer.addAll(stream.sublist(i, (i + step).clamp(0, stream.length)));
      }
      expect(buffer.buffer, [0x30, 3, 1, 2, 3, 0x90, 1, 7], reason: '$step');
      expect(dropped, [true]);
    }
    final buffer = make()..addAll([0x30, 0xFF, 0xFF, 0xFF, 0xFF, 1, 2, 3]);
    expect(nonsense, 1);
    buffer.addAll([0x30, 1, 1]);
    expect(buffer.buffer, isEmpty);
  });

  test('closing ends a connection still being made', () async {
    final server = await _TinyServer.start(answer: null);
    addTearDown(server.close);
    final sink = BrokerSink();
    final trying = expectLater(
      sink.connect(_dial(server.port)),
      _failsWith(MqttProblem.unreachable),
    );
    await wait();
    expect(server.got, hasLength(1), reason: 'greeted, not answered');
    expect(server.left, isFalse);
    await sink.close();
    await trying.timeout(const Duration(seconds: 1));
    await wait();
    expect(server.left, isTrue);

    // And before the greeting.
    final early = await _TinyServer.start();
    addTearDown(early.close);
    final second = BrokerSink();
    final never = expectLater(
      second.connect(_dial(early.port)),
      _failsWith(MqttProblem.unreachable),
    );
    await second.close();
    await never.timeout(const Duration(seconds: 1));
    await wait();
    expect(early.got, isEmpty);
    // It may have got as far as a connection, but it doesn't keep it.
    expect(early.left, early.callers > 0);
  });

  test('tells a refused sign-in from a server that isn’t there', () async {
    for (final code in [4, 5]) {
      final server = await _TinyServer.start(answer: code);
      await expectLater(
        BrokerSink().connect(_dial(server.port)),
        _failsWith(MqttProblem.signIn),
      );
      await server.close();
    }
    final gone = await _TinyServer.start();
    final port = gone.port;
    await gone.close();
    await expectLater(
      BrokerSink().connect(_dial(port)),
      _failsWith(MqttProblem.unreachable),
    );
  });

  test(
    'without encryption nothing outside the local network is dialled',
    () async {
      for (final host in ['192.0.2.1', '2001:db8::1']) {
        await expectLater(
          BrokerSink().connect(_dial(1883, host: host)),
          _failsWith(MqttProblem.clearText),
        );
      }
    },
  );
}
