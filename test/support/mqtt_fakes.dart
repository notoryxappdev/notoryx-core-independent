import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:notoryx_core/app/mqtt_bridge.dart';
import 'package:notoryx_core/radio/radio.dart';

/// A server that isn't there: it remembers what it was told.
class FakeBroker {
  final dials = <MqttDial>[];
  final sent = <({String topic, String message, bool retain})>[];
  final topics = <String>[];
  final _open = <_FakeSink>{};

  /// What goes wrong with the next connections, or null.
  MqttProblem? problem;

  MqttSink sink() => _FakeSink(this);

  /// How many connections are open.
  int get open => _open.length;

  /// The packets sent, without the messages about being there.
  List<String> get packets => [
    for (final s in sent)
      if (!s.topic.endsWith('/status')) s.message,
  ];

  /// Loses every connection.
  void drop() {
    for (final s in _open.toList()) {
      _open.remove(s);
      s._lost.complete();
    }
  }

  /// Passes on [rx] as heard by [observer].
  void tell(String observer, RxLog rx) => tellRaw(
    'meshcore/XYZ/${observer.toUpperCase()}/packets',
    jsonEncode({
      'origin': 'Ridge Relay',
      'origin_id': observer.toUpperCase(),
      'type': 'PACKET',
      'direction': 'rx',
      'raw': toHex(rx.packet).toUpperCase(),
      'SNR': '5',
      'RSSI': '-90',
    }),
  );

  void tellRaw(String topic, String message) {
    for (final s in _open) {
      s._messages.add((
        topic: topic,
        payload: Uint8List.fromList(utf8.encode(message)),
      ));
    }
  }
}

class _FakeSink implements MqttSink {
  _FakeSink(this._broker);

  final FakeBroker _broker;
  final _messages =
      StreamController<({String topic, Uint8List payload})>.broadcast();
  final _lost = Completer<void>();

  @override
  Future<void> connect(MqttDial dial) async {
    _broker.dials.add(dial);
    if (_broker.problem case final problem?) throw MqttFailure(problem);
    _broker._open.add(this);
  }

  @override
  void publish(String topic, String message, {bool retain = false}) =>
      _broker.sent.add((topic: topic, message: message, retain: retain));

  @override
  void subscribe(String topic) => _broker.topics.add(topic);

  @override
  Stream<({String topic, Uint8List payload})> get messages => _messages.stream;

  @override
  Future<void> get lost => _lost.future;

  @override
  Future<void> close() async => _broker._open.remove(this);
}
