/// The MQTT library's client with two things it can't do by itself: turning
/// away messages that are too long while they arrive, and letting go of a
/// connection that is still being made.
library;

// The library has no public way to either, but gives subclasses its parts.
// ignore_for_file: invalid_use_of_protected_member

import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

/// Cuts what arrives into MQTT messages and passes only those on whose
/// length, as given in their first bytes, is at most [most]. A longer one is
/// thrown away as it comes in, so it never fills the memory.
final class BoundedBuffer extends MqttByteBuffer {
  BoundedBuffer({
    required this.most,
    required this.onTooLong,
    required this.onNonsense,
  }) : super.fromList(const []);

  final int most;

  /// Called once for each message thrown away, with whether it was a
  /// published one.
  final void Function({required bool published}) onTooLong;

  /// Called when what arrives can't be MQTT. Nothing is passed on after it.
  final void Function() onNonsense;

  /// The first bytes of a message whose length isn't known yet.
  final _start = <int>[];

  /// How much of the current message is still to come.
  int _left = 0;
  bool _dropping = false;
  bool _nonsense = false;

  @override
  void addAll(List<int> data) {
    var i = 0;
    while (i < data.length && !_nonsense) {
      if (_left > 0) {
        final n = _left < data.length - i ? _left : data.length - i;
        if (!_dropping) super.addAll(data.sublist(i, i + n));
        _left -= n;
        i += n;
        continue;
      }
      final byte = data[i++];
      _start.add(byte);
      if (_start.length == 1) continue;
      if (byte & 0x80 != 0) {
        // The length has at most four bytes.
        if (_start.length < 5) continue;
        _nonsense = true;
        onNonsense();
        return;
      }
      for (var b = _start.length - 1; b > 0; b--) {
        _left = (_left << 7) | (_start[b] & 0x7F);
      }
      _dropping = _left > most;
      if (_dropping) {
        onTooLong(published: _start.first >> 4 == 3);
      } else {
        super.addAll(_start);
      }
      _start.clear();
    }
  }
}

/// See the library comment. Set [bound] up before connecting.
final class BoundedMqttClient extends MqttServerClient {
  BoundedMqttClient(super.server, super.clientIdentifier, super.port)
    : super.withPort(maxConnectionAttempts: 1);

  /// Makes the buffer for a new connection.
  BoundedBuffer Function()? bound;

  MqttConnectionHandlerBase? _handler;

  @override
  set connectionHandler(MqttConnectionHandlerBase? handler) {
    super.connectionHandler = handler;
    if (handler == null) return;
    _handler = handler;
    // The first message sent comes right after the connection is made.
    handler.registerForAllSentMessages((message) {
      final buffer = message is MqttConnectMessage ? bound?.call() : null;
      if (buffer == null) return true;
      final connection = handler.connection;
      buffer.addAll(connection.messageStream.buffer ?? const []);
      connection.messageStream = buffer;
      return true;
    });
  }

  /// Ends the connection, also one that is still being made: nothing is sent
  /// over that one any more, and it is closed as soon as it is there.
  void letGo() {
    disconnect();
    final handler = _handler;
    if (handler == null) return;
    handler.connectTimer.cancel();
    // What is still under way would otherwise wait for an answer to a
    // greeting that is never sent.
    handler.connectTimer = MqttCancellableAsyncSleep(0);
    handler.stopListening();
  }
}
