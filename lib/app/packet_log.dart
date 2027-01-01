import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../radio/radio.dart';
import 'connection.dart';

/// One packet the radio heard, with when and how well.
typedef HeardPacket = ({
  DateTime at,
  double snr,
  int rssi,
  PacketHeader? header,
  int length,

  /// The packet as it came over the air.
  Uint8List raw,

  /// The key of the radio that heard it, or null when not known.
  String? radioKey,
});

/// The packets heard while connected this run, newest last. Keeps the
/// latest [PacketLog.capacity]; nothing is saved.
final packetLogProvider = NotifierProvider<PacketLog, List<HeardPacket>>(
  PacketLog.new,
);

class PacketLog extends Notifier<List<HeardPacket>> {
  static const capacity = 2000;

  /// How many were heard since the start or the last [clear], also those
  /// that are no longer kept.
  int get heard => _heard;
  int _heard = 0;
  String? _radioKey;

  StreamSubscription<RxLog>? _sub;

  /// Whether new packets are being added. Paused keeps the list still to
  /// read it.
  bool paused = false;

  @override
  List<HeardPacket> build() {
    ref.listen(
      connectionProvider,
      (_, next) => _follow(next),
      fireImmediately: true,
    );
    ref.onDispose(() => _sub?.cancel());
    return const [];
  }

  void _follow(RadioConnectionState state) {
    unawaited(_sub?.cancel());
    _sub = null;
    if (state is! Connected) return;
    _radioKey = state.radio.key;
    _sub = state.sync.heard.listen(add);
  }

  /// Records [log], heard now.
  void add(RxLog log, {DateTime? at}) {
    if (paused) return;
    final entry = (
      at: at ?? DateTime.now(),
      snr: log.snr,
      rssi: log.rssi,
      header: PacketHeader.parse(log.packet),
      length: log.packet.length,
      raw: log.packet,
      radioKey: _radioKey,
    );
    _heard++;
    final next = [...state, entry];
    state = next.length > capacity
        ? next.sublist(next.length - capacity)
        : next;
  }

  void clear() {
    _heard = 0;
    state = const [];
  }

  void setPaused(bool value) {
    paused = value;
    ref.notifyListeners();
  }
}
