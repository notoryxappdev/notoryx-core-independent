import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:notoryx_core/app/mdns.dart';
import 'package:notoryx_core/app/wifi_radios.dart';

List<int> _u16(int v) => [v >> 8 & 0xFF, v & 0xFF];

/// [labels] written out in full.
List<int> mdnsName(List<String> labels) => [
  for (final l in labels) ...[utf8.encode(l).length, ...utf8.encode(l)],
  0,
];

const mdnsService = ['_meshcore', '_tcp', 'local'];

List<int> mdnsRecord(
  List<String> name,
  int type,
  List<int> data, {
  int ttl = 120,
}) => [
  ...mdnsName(name),
  ..._u16(type),
  ..._u16(0x8001),
  ..._u16(0),
  ..._u16(ttl),
  ..._u16(data.length),
  ...data,
];

Uint8List mdnsAnswer(List<List<int>> records) => Uint8List.fromList([
  0, 0, 0x84, 0, 0, 0, //
  ..._u16(records.length),
  0, 0, 0, 0,
  for (final r in records) ...r,
]);

/// Everything a radio called [name] says about itself.
Uint8List radioAnnouncement(
  String name, {
  List<int> address = const [192, 168, 1, 50],
  int port = 5000,
  String? node,
  bool withAddress = true,
}) => mdnsAnswer([
  mdnsRecord(mdnsService, MdnsType.ptr, mdnsName([name, ...mdnsService])),
  mdnsRecord(
    [name, ...mdnsService],
    MdnsType.srv,
    [
      0, 0, 0, 0, //
      ..._u16(port),
      ...mdnsName(['host-$name', 'local']),
    ],
  ),
  if (node != null)
    mdnsRecord(
      [name, ...mdnsService],
      MdnsType.txt,
      [
        utf8.encode('node-name=$node').length,
        ...utf8.encode('node-name=$node'),
      ],
    ),
  if (withAddress) mdnsRecord(['host-$name', 'local'], MdnsType.a, address),
]);

/// A local network that says what the test tells it to.
class FakeMdnsSocket implements MdnsSocket {
  final _said = StreamController<({Uint8List data, String sender})>();
  final asked = <Uint8List>[];
  bool closed = false;

  void say(Uint8List data, {String sender = '192.168.1.50'}) {
    if (!closed) _said.add((data: data, sender: sender));
  }

  @override
  Stream<({Uint8List data, String sender})> get datagrams => _said.stream;

  @override
  void ask(Uint8List question) => asked.add(question);

  @override
  void close() => closed = true;
}
