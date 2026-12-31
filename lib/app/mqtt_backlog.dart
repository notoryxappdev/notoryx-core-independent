/// The packets waiting for an MQTT server. Everything that is to be sent
/// goes through here, so nothing is lost when the server can't be reached or
/// the limit is used up.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

/// The most packets kept for one server, and for how long.
const mqttMaxWaiting = 5000;
const mqttKeepWaiting = Duration(hours: 72);

/// The most packets sent to one server in a minute.
const mqttPerMinute = 60;

/// A packet waiting to be sent.
final class WaitingPacket {
  const WaitingPacket({
    required this.raw,
    required this.snr,
    required this.rssi,
    required this.at,
    required this.own,
  });

  final Uint8List raw;
  final double snr;
  final int rssi;

  /// When the radio heard it.
  final DateTime at;

  /// Whether it looked like the person's own traffic, so that the choice
  /// about that still counts when it is finally sent.
  final bool own;

  List<Object> toJson() => [
    base64.encode(raw),
    snr,
    rssi,
    at.millisecondsSinceEpoch,
    if (own) 1,
  ];

  static WaitingPacket? fromJson(Object? j) {
    if (j
        case [final String raw, final num snr, final int rssi, final int at] ||
            [
              final String raw,
              final num snr,
              final int rssi,
              final int at,
              1,
            ]) {
      try {
        return WaitingPacket(
          raw: base64.decode(raw),
          snr: snr.toDouble(),
          rssi: rssi,
          at: DateTime.fromMillisecondsSinceEpoch(at),
          own: (j as List).length == 5,
        );
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}

/// The waiting packets, the oldest first. When there are too many, or some
/// are too old, the oldest go.
final class MqttBacklog {
  MqttBacklog({this.most = mqttMaxWaiting, this.keep = mqttKeepWaiting});

  final int most;
  final Duration keep;
  final _packets = ListQueue<WaitingPacket>();
  bool _changed = false;

  int get length => _packets.length;
  bool get isEmpty => _packets.isEmpty;

  /// Whether anything changed since the last [toJson].
  bool get changed => _changed;

  void add(WaitingPacket p, DateTime now) {
    _packets.add(p);
    _changed = true;
    trim(now);
  }

  /// Drops what is over the limits.
  void trim(DateTime now) {
    while (_packets.length > most ||
        (_packets.isNotEmpty && now.difference(_packets.first.at) > keep)) {
      _packets.removeFirst();
      _changed = true;
    }
  }

  WaitingPacket? get first => _packets.isEmpty ? null : _packets.first;

  void removeFirst() {
    _packets.removeFirst();
    _changed = true;
  }

  String toJson() {
    _changed = false;
    return jsonEncode([for (final p in _packets) p.toJson()]);
  }

  /// Puts stored packets in front of what is there. Unreadable ones are
  /// left out.
  void restore(String? raw, DateTime now) {
    if (raw == null) return;
    try {
      final list = jsonDecode(raw);
      if (list is! List<Object?>) return;
      for (final j in list.reversed) {
        if (WaitingPacket.fromJson(j) case final p?) _packets.addFirst(p);
      }
    } on FormatException {
      return;
    }
    trim(now);
  }
}

/// Lets [most] things through in any minute, counted when they go out.
final class MinuteLimit {
  MinuteLimit([this.most = mqttPerMinute]);

  final int most;
  final _sent = ListQueue<DateTime>();
  static const _minute = Duration(minutes: 1);

  /// How long until the next may go. Zero when it may go now.
  Duration wait(DateTime now) {
    // A clock that was set back would otherwise hold everything up.
    if (_sent.isNotEmpty && _sent.last.isAfter(now)) _sent.clear();
    while (_sent.isNotEmpty && now.difference(_sent.first) >= _minute) {
      _sent.removeFirst();
    }
    return _sent.length < most
        ? Duration.zero
        : _minute - now.difference(_sent.first);
  }

  void sent(DateTime now) => _sent.add(now);
}
