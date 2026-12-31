// The real connection, against a tiny MQTT server on this machine's own
// loopback address. Nothing leaves the machine.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mqtt_bridge.dart';

/// Understands just enough MQTT 3.1.1 to answer.
class _TinyServer {
  _TinyServer(this._listener, this._answer) {
    _listener.listen((socket) {
      _socket = socket;
      socket.listen(_take, onError: (Object _) {}, onDone: () {});
    });
  }

  static Future<_TinyServer> start({int answer = 0}) async => _TinyServer(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    answer,
  );

  final ServerSocket _listener;

  /// The return code for a connection.
  final int _answer;
  Socket? _socket;
  final _bytes = <int>[];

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
          _socket!.add([0x20, 2, 0, _answer]);
        case 8:
          _socket!.add([0x90, 3, packet.$2[0], packet.$2[1], 0]);
      }
    }
  }

  void say(String topic, String text) {
    final t = utf8.encode(topic);
    final body = [t.length >> 8, t.length & 0xFF, ...t, ...utf8.encode(text)];
    _socket!.add([0x30, body.length, ...body]);
  }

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
