/// Sorting the packets heard by what they carry, and writing them as a
/// table for other programs.
library;

import '../radio/radio.dart';
import 'csv.dart';
import 'mqtt_packets.dart' show mqttPacketHash;
import 'network_stats_share.dart' show readHeard;
import 'packet_log.dart';

/// What a packet carries, in the groups the packet log can be narrowed to.
enum PacketGroup {
  adverts,
  channel,
  direct,
  receipts,
  paths,
  traces,
  control,
  other;

  static PacketGroup of(HeardPacket packet) => switch (packet.header?.payload) {
    PayloadKind.advert => adverts,
    PayloadKind.groupText || PayloadKind.groupData => channel,
    PayloadKind.text ||
    PayloadKind.request ||
    PayloadKind.response ||
    PayloadKind.anonRequest => direct,
    PayloadKind.ack => receipts,
    PayloadKind.path => paths,
    PayloadKind.trace => traces,
    PayloadKind.control => control,
    _ => other,
  };
}

/// Those of [packets] in one of [groups], or all of them without any.
List<HeardPacket> packetsIn(
  List<HeardPacket> packets,
  Set<PacketGroup> groups,
) => groups.isEmpty
    ? packets
    : [
        for (final p in packets)
          if (groups.contains(PacketGroup.of(p))) p,
      ];

/// The mark that is the same for every copy of [packet], however it came.
/// Null when it can't be read.
String? packetHash(HeardPacket packet) {
  final read = readHeard(packet.raw);
  return read == null ? null : mqttPacketHash(packet.raw, read);
}

/// Whether [packet] is flooding. Null when it can't be read.
bool? isFlooding(HeardPacket packet) => switch (packet.header?.route) {
  null => null,
  RouteKind.flood || RouteKind.transportFlood => true,
  _ => false,
};

/// [packets], oldest first as they are kept, as CSV. It holds the packets
/// themselves, so what an advert says about a place is in it.
String packetsCsv(List<HeardPacket> packets) {
  final out = StringBuffer(
    'time_utc,type,route,hops,snr_db,rssi_dbm,length,hash,raw\r\n',
  );
  for (final p in packets) {
    out
      ..write(
        [
          p.at.toUtc().toIso8601String(),
          p.header?.payload.name ?? '',
          switch (isFlooding(p)) {
            true => 'flood',
            false => 'direct',
            null => '',
          },
          p.header?.hops.join('>') ?? '',
          if (p.snr.isFinite) p.snr.toStringAsFixed(2) else '',
          '${p.rssi}',
          '${p.length}',
          packetHash(p) ?? '',
          toHex(p.raw),
        ].map(_cell).join(','),
      )
      ..write('\r\n');
  }
  return out.toString();
}

/// A signal below zero is a number, not a formula to be wary of.
String _cell(String text) => num.tryParse(text) != null ? text : csvCell(text);
