import 'dart:convert';
import 'dart:typed_data';

import 'package:notoryx_core/radio/radio.dart';

/// Radio-side frames for tests, laid out the way the firmware writes them.
List<int> u32(int v) =>
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();

List<int> padded(String text, int width) {
  final encoded = utf8.encode(text);
  return [...encoded, ...List.filled(width - encoded.length, 0)];
}

final testKey = List.generate(32, (i) => i + 1);

List<int> okFrame() => [ResponseCode.ok];

List<int> errorFrame(RadioErrorCode code) => [ResponseCode.error, code.value];

List<int> selfInfoFrame({
  List<int>? key,
  String name = 'Test Node',
  double? latitude,
  double? longitude,
  int frequencyKhz = 910525,
  int bandwidthHz = 62500,
  int spreadingFactor = 7,
  int codingRate = 5,
  int txPower = 22,
  int maxTxPower = 22,
  int multiAcks = 0,
  int locationPolicy = 0,
  int telemetry = 0,
  bool manualAdd = false,
}) => [
  ResponseCode.selfInfo,
  NodeType.chat.value,
  txPower & 0xFF,
  maxTxPower,
  ...key ?? testKey,
  ...i32(((latitude ?? 0) * 1e6).round()),
  ...i32(((longitude ?? 0) * 1e6).round()),
  multiAcks,
  locationPolicy,
  telemetry,
  manualAdd ? 1 : 0,
  ...u32(frequencyKhz),
  ...u32(bandwidthHz),
  spreadingFactor,
  codingRate,
  ...utf8.encode(name),
];

List<int> u16(int v) => [v & 0xFF, (v >> 8) & 0xFF];

List<int> i32(int v) =>
    (ByteData(4)..setInt32(0, v, Endian.little)).buffer.asUint8List();

List<int> deviceInfoFrame({
  int versionCode = 14,
  int maxChannels = 8,
  int maxContacts = 100,
  int pathHashMode = 0,
  bool clientRepeat = false,
}) => [
  ResponseCode.deviceInfo,
  versionCode,
  maxContacts ~/ 2,
  maxChannels,
  ...u32(0),
  ...padded('', 12),
  ...padded('Test Board', 40),
  ...padded('v1.18.0', 20),
  clientRepeat ? 1 : 0,
  pathHashMode,
];

List<int> contactFrame(
  String name, {
  int keyByte = 1,
  int lastModified = 1,
  NodeType type = NodeType.chat,
  double? latitude,
  double? longitude,
  int lastAdvert = 0,
}) => [
  ResponseCode.contact,
  ...List.filled(32, keyByte),
  type.value,
  0,
  pathUnknown,
  ...List.filled(64, 0),
  ...padded(name, 32),
  ...u32(lastAdvert),
  ...i32(((latitude ?? 0) * 1e6).round()),
  ...i32(((longitude ?? 0) * 1e6).round()),
  ...u32(lastModified),
];

List<int> channelInfoFrame(int index, String name) => [
  ResponseCode.channelInfo,
  index,
  ...padded(name, 32),
  ...List.filled(16, name.isEmpty ? 0 : 7),
];

List<int> channelMessageFrame(String text, {int channel = 0}) => [
  ResponseCode.channelMessageV3,
  12,
  0,
  0,
  channel,
  pathUnknown,
  0,
  ...u32(1700000000),
  ...utf8.encode(text),
];

/// A post on [slot] as it arrives, sent [at] this Unix time.
ChannelMessage channelPost(String text, int at, {int slot = 0}) => decodeFrame(
  channelMessageFrame(text, channel: slot)..replaceRange(7, 11, u32(at)),
) as ChannelMessage;

/// A repeater's 56-byte status block, as in the firmware's RepeaterStats.
List<int> repeaterStatusBlock({int battery = 4100, int upTime = 90061}) => [
  ...u16(battery),
  ...u16(2), // queue
  ...u16(-110 & 0xFFFF), // noise floor
  ...u16(-85 & 0xFFFF), // last RSSI
  ...u32(1200), // received
  ...u32(900), // sent
  ...u32(300), // air time
  ...u32(upTime),
  ...u32(400), // sent flood
  ...u32(500), // sent direct
  ...u32(700), // received flood
  ...u32(500), // received direct
  ...u16(0), // error events
  ...u16(26), // last SNR x4 = 6.5 dB
  ...u16(3), // direct dups
  ...u16(40), // flood dups
  ...u32(800), // receive air time
  ...u32(5), // receive errors
];

/// The radio's report of an advert it heard, sent [at] this Unix time by
/// [key] and passed on by the repeaters with the IDs in [path]. The low two
/// bits of [header] say how it travelled: 0x11 is a flooded advert.
List<int> heardAdvertFrame({
  required int at,
  List<int>? key,
  List<List<int>> path = const [],
  double snr = 5,
  int header = 0x11,
}) => [
  PushCode.rxLog,
  (snr * 4).round() & 0xFF,
  -90 & 0xFF,
  header,
  if (header & 3 case 0 || 3) ...[0x34, 0x12, 0, 0], // region codes
  if (path.isEmpty) 0 else (path.first.length - 1) << 6 | path.length,
  for (final id in path) ...id,
  ...key ?? testKey,
  ...u32(at),
  ...List.filled(64, 0x5A), // signature
  0x81, // a chat node, with its name
  ...utf8.encode('Test Node'),
];
