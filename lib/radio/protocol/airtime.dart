/// How long a packet keeps the channel busy, worked out the way Semtech's
/// data sheets describe it, for the frames MeshCore firmware sends.
library;

import 'dart:math' as math;

import 'frames.dart';

/// Time on air for [bytes] sent with [radio]'s LoRa settings.
Duration loraAirtime(int bytes, SelfInfo radio) {
  final sf = radio.spreadingFactor;
  final bandwidth = radio.bandwidthKhz;
  if (sf < 5 || sf > 12 || bandwidth <= 0) return Duration.zero;
  final symbolMs = math.pow(2, sf) / bandwidth;
  // The firmware sends a longer lead-in at the faster settings.
  final leadIn = sf <= 8 ? 32 : 16;
  final sync = sf <= 6 ? 6.25 : 4.25;
  // Long symbols are sent with two bits fewer each, to survive drift.
  final bitsPerSymbol = symbolMs >= 16 ? sf - 2 : sf;
  // A checksum and an explicit header go with every packet.
  final bits = 8 * bytes + 16 + 20 - 4 * sf + (sf <= 6 ? 0 : 8);
  final blocks = (math.max(bits, 0) / (4 * bitsPerSymbol)).ceil();
  // Older firmware reports 4/5 to 4/8 as 1 to 4.
  final coding = radio.codingRate < 5 ? radio.codingRate + 4 : radio.codingRate;
  final symbols = leadIn + sync + 8 + blocks * coding;
  return Duration(microseconds: (symbols * symbolMs * 1000).round());
}

/// Packet header, path length, and the scrambled part in whole blocks.
int _textPacket(int addressBytes, int textBytes, {bool region = false}) =>
    2 +
    (region ? 4 : 0) +
    addressBytes +
    2 +
    ((4 + 1 + textBytes + 15) ~/ 16) * 16;

/// Bytes on air for a channel post of [textBytes] from a radio whose name
/// takes [nameBytes], before anyone has passed it on.
int channelPacketBytes(int textBytes, int nameBytes, {bool region = false}) =>
    _textPacket(1, nameBytes + 2 + textBytes, region: region);

/// Bytes on air for a direct message of [textBytes] with [routeBytes] of
/// route in it.
int directPacketBytes(int textBytes, {int routeBytes = 0}) =>
    _textPacket(2, textBytes) + routeBytes;

/// Bytes on air for a channel datagram with [payloadBytes] in it. Its type
/// and length are scrambled along with it.
int channelDataPacketBytes(int payloadBytes, {bool region = false}) =>
    2 + (region ? 4 : 0) + 1 + 2 + ((3 + payloadBytes + 15) ~/ 16) * 16;
