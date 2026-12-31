import 'dart:async';
import 'dart:convert';

import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/radio/radio.dart';

import 'fake_radio_link.dart';
import 'radio_frames.dart';
import 'scripted_radio.dart';

/// A radio that can be connected to again and again, and keeps what it has.
class RadioOnTheShelf {
  RadioOnTheShelf(this.name, int keyByte, {Map<int, (String, int)>? channels})
    : key = List.filled(32, keyByte),
      channels = {
        for (final MapEntry(key: slot, value: (name, secret))
            in (channels ?? const {0: ('Public', 0x8b), 1: ('#trail', 0x11)})
                .entries)
          slot: (name, List.filled(16, secret)),
      };

  final String name;
  final List<int> key;
  final Map<int, (String, List<int>)> channels;

  /// Messages the radio holds until a phone takes them.
  final queue = <List<int>>[];

  /// People it knows, by the byte their key is made of.
  final people = <int, String>{1: 'Sam'};

  /// Whether connecting fails, or hangs until [release].
  bool outOfReach = false;
  Completer<void>? hold;

  /// Every connection made to it, the last one live.
  final radios = <ScriptedRadio>[];
  int tries = 0;

  ScriptedRadio get radio => radios.last;
  String get hexKey => PublicKey(key).hex;

  /// What went out on any connection, in order.
  List<String> get sentTexts => [for (final r in radios) ...r.sentTexts];

  Future<RadioLink> open() async {
    tries++;
    if (hold case final hold?) await hold.future;
    if (outOfReach) throw const LinkClosedException('out of reach');
    final link = FakeRadioLink();
    final radio = ScriptedRadio(link)
      ..key = key
      ..name = name
      ..queue.addAll(queue);
    queue.clear();
    radio.channels
      ..clear()
      ..addAll(channels);
    radio.contacts
      ..clear()
      ..addAll([
        for (final MapEntry(key: byte, value: name) in people.entries)
          contactFrame(name, keyByte: byte, lastModified: 10),
      ]);
    radios.add(radio);
    return link;
  }

  /// Hears [frames] over the air now, or keeps them while it's off.
  void hears(List<List<int>> frames) {
    if (radios.isEmpty) {
      queue.addAll(frames);
      return;
    }
    radio.queue.addAll(frames);
    radio.link.emit([PushCode.messagesWaiting]);
  }

  void hearsPost(String text, {int slot = 1, int at = 1700000000}) => hears([
    channelMessageFrame(text, channel: slot)..replaceRange(7, 11, u32(at)),
  ]);

  void hearsDirect(String text, {int from = 1, int at = 1700000100}) => hears([
    [
      ResponseCode.contactMessageV3,
      ...[0, 0, 0],
      ...List.filled(6, from),
      ...[0, 0],
      ...u32(at),
      ...utf8.encode(text),
    ],
  ]);

  void drop() => radio.link.drop();
}

/// Connects to [RadioOnTheShelf]s by their address.
class ShelfConnector implements RadioConnector {
  ShelfConnector(this.shelf);

  /// The radios, by Bluetooth address, USB port or host.
  final Map<String, RadioOnTheShelf> shelf;

  /// What was opened, in order.
  final opened = <String>[];

  /// How many Bluetooth radios were being opened at once, at most.
  int most = 0;
  int _opening = 0;

  @override
  bool get supportsUsb => true;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => Stream.fromIterable([
    for (final MapEntry(key: address, value: radio) in shelf.entries)
      BleTarget(deviceId: address, label: radio.name, rssi: -60),
  ]);

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async {
    final address = switch (target) {
      BleTarget(:final deviceId) => deviceId,
      UsbTarget(:final id) => id,
      TcpTarget(:final host) => host,
      DemoTarget() => 'demo',
    };
    opened.add(address);
    if (target is BleTarget && ++_opening > most) most = _opening;
    try {
      return await shelf[address]!.open();
    } finally {
      if (target is BleTarget) _opening--;
    }
  }
}

BleTarget ble(String address) => BleTarget(deviceId: address, label: address);
