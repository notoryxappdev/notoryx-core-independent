import 'dart:convert';
import 'dart:typed_data';

import 'area_limit.dart';
import 'bytes.dart';
import 'codes.dart';
import 'contact.dart';
import 'public_key.dart';

/// A frame the app sends to the radio. Each command knows its own layout, and
/// [encode] refuses to build a frame larger than the radio accepts.
sealed class RadioCommand {
  const RadioCommand();

  void _write(FrameWriter out);

  /// Whether this puts something on the air. A command line can do
  /// anything, so it counts too.
  bool get goesOnAir => switch (this) {
    SendSelfAdvert() ||
    SendControlData() ||
    SendChannelData() ||
    SendRawPacket() ||
    SendTextMessage() ||
    SendChannelText() ||
    SendChannelTextInArea() ||
    SendLogin() ||
    SendStatusRequest() ||
    SendTracePath() ||
    ShareContact() ||
    SendBinaryRequest() ||
    SendAnonRequest() ||
    SendPathDiscovery() ||
    RunCliCommand() => true,
    // Without a node the radio reads its own sensors.
    SendTelemetryRequest(:final node) => node != null,
    _ => false,
  };

  /// Whether this changes how the radio talks to its network, or whom it
  /// takes into its contacts.
  bool get changesRadio => switch (this) {
    SetRadioParams() ||
    SetOtherParams() ||
    SetAutoAddConfig() ||
    SetTxPower() ||
    SetPathHashSize() ||
    ImportPrivateKey() => true,
    _ => false,
  };

  Uint8List encode() {
    final out = FrameWriter();
    _write(out);
    final frame = out.toBytes();
    if (frame.length > maxFrameSize) {
      throw ArgumentError(
        '$runtimeType: ${frame.length}-byte frame exceeds '
        'the $maxFrameSize-byte limit',
      );
    }
    return frame;
  }
}

/// Opens the session. The radio answers with its self info.
final class AppStart extends RadioCommand {
  const AppStart({this.appName = 'NOTORYX Core'});

  final String appName;

  @override
  void _write(FrameWriter out) {
    out.u8(CommandCode.appStart);
    out.bytes(Uint8List(7));
    out.string(appName);
  }
}

/// Asks for firmware details and tells the radio which protocol version the
/// app speaks.
final class DeviceQuery extends RadioCommand {
  const DeviceQuery({this.protocolVersion = appProtocolVersion});

  final int protocolVersion;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.deviceQuery)
      ..u8(protocolVersion);
  }
}

/// Streams the contact table: a start frame, one frame per contact, then an
/// end frame. With [since], only contacts changed after that radio time.
final class GetContacts extends RadioCommand {
  const GetContacts({this.since});

  final int? since;

  @override
  void _write(FrameWriter out) {
    out.u8(CommandCode.getContacts);
    if (since case final since?) out.u32(since);
  }
}

final class GetDeviceTime extends RadioCommand {
  const GetDeviceTime();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.getDeviceTime);
}

/// Sets the radio clock. The radio refuses to move its clock backwards.
final class SetDeviceTime extends RadioCommand {
  const SetDeviceTime(this.unixSeconds);

  final int unixSeconds;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setDeviceTime)
      ..u32(unixSeconds);
  }
}

/// Broadcasts this node's advert, to neighbours only or flooded mesh-wide.
final class SendSelfAdvert extends RadioCommand {
  const SendSelfAdvert({this.flood = false});

  final bool flood;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendSelfAdvert)
      ..u8(flood ? 1 : 0);
  }
}

/// Marks the floods that follow with a region, or clears it when [key] is
/// null.
/// A zero-hop control packet, such as a repeater discover ping.
final class SendControlData extends RadioCommand {
  const SendControlData(this.payload);

  final List<int> payload;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendControlData)
      ..bytes(payload);
  }
}

/// Asks for the radio's identity private key.
final class ExportPrivateKey extends RadioCommand {
  const ExportPrivateKey();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.exportPrivateKey);
}

/// Gives the radio a new identity: a 64-byte private key.
final class ImportPrivateKey extends RadioCommand {
  ImportPrivateKey(List<int> key) : key = List.unmodifiable(key) {
    if (key.length != 64) {
      throw ArgumentError.value(key.length, 'key', 'must be 64 bytes');
    }
  }

  final List<int> key;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.importPrivateKey)
      ..bytes(key);
  }
}

/// Starts collecting data for the radio to sign.
final class SignStart extends RadioCommand {
  const SignStart();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.signStart);
}

/// The next piece of data to sign.
final class SignData extends RadioCommand {
  const SignData(this.chunk);

  final List<int> chunk;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.signData)
      ..bytes(chunk);
  }
}

/// Signs everything sent since [SignStart] with the radio's key.
final class SignFinish extends RadioCommand {
  const SignFinish();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.signFinish);
}

/// A datagram on a channel, flooded.
final class SendChannelData extends RadioCommand {
  const SendChannelData({
    required this.channel,
    required this.dataType,
    required this.payload,
  });

  final int channel;
  final int dataType;
  final List<int> payload;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendChannelData)
      ..u8(channel)
      ..u8(0xFF) // flood
      ..u8(dataType & 0xFF)
      ..u8(dataType >> 8)
      ..bytes(payload);
  }
}

/// Sends a whole packet as given, as if this radio had made it.
final class SendRawPacket extends RadioCommand {
  const SendRawPacket(this.packet, {this.priority = 1});

  final Uint8List packet;
  final int priority;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendRawPacket)
      ..u8(priority)
      ..bytes(packet);
  }
}

final class SetFloodScope extends RadioCommand {
  const SetFloodScope(this.key);

  final Uint8List? key;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setFloodScope)
      ..u8(0);
    if (key case final k?) out.bytes(k);
  }
}

/// Renames this node. The radio keeps at most 31 bytes.
final class SetAdvertName extends RadioCommand {
  const SetAdvertName(this.name);

  final String name;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setAdvertName)
      ..bytes(utf8Prefix(name, 31));
  }
}

final class SetAdvertPosition extends RadioCommand {
  const SetAdvertPosition({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setAdvertLatLon)
      ..i32(toMicrodegrees(latitude))
      ..i32(toMicrodegrees(longitude));
  }
}

/// Adds a contact, or updates it if the radio already has that key.
final class AddOrUpdateContact extends RadioCommand {
  const AddOrUpdateContact(this.contact);

  final RadioContact contact;

  @override
  void _write(FrameWriter out) {
    final path = Uint8List(maxPathSize)
      ..setRange(
        0,
        contact.outPath.length.clamp(0, maxPathSize),
        contact.outPath,
      );
    out
      ..u8(CommandCode.addUpdateContact)
      ..bytes(contact.publicKey.bytes)
      ..u8(contact.type.value)
      ..u8(contact.flags)
      ..u8(contact.outPathLength)
      ..bytes(path)
      ..fixedString(contact.name, 32)
      ..u32(contact.lastAdvert)
      ..i32(toMicrodegrees(contact.latitude))
      ..i32(toMicrodegrees(contact.longitude))
      ..u32(contact.lastModified);
  }
}

final class RemoveContact extends RadioCommand {
  const RemoveContact(this.publicKey);

  final PublicKey publicKey;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.removeContact)
      ..bytes(publicKey.bytes);
  }
}

/// Forgets the stored route to a contact so the next message floods.
final class ResetPath extends RadioCommand {
  const ResetPath(this.publicKey);

  final PublicKey publicKey;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.resetPath)
      ..bytes(publicKey.bytes);
  }
}

/// Takes the next queued message off the radio, or gets "no more messages".
final class SyncNextMessage extends RadioCommand {
  const SyncNextMessage();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.syncNextMessage);
}

/// Sends a direct message. The radio replies with a sent frame whose ack code
/// later comes back in a send-confirmed push when the recipient receives it.
final class SendTextMessage extends RadioCommand {
  const SendTextMessage({
    required this.recipient,
    required this.text,
    required this.timestamp,
    this.attempt = 0,
    this.type = TextType.plain,
  });

  final PublicKey recipient;
  final String text;

  /// Unix seconds. Resends of the same message keep the same timestamp.
  final int timestamp;

  /// 0 for the first try, counting up on resends.
  final int attempt;

  final TextType type;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendTextMessage)
      ..u8(type.value)
      ..u8(attempt)
      ..u32(timestamp)
      ..bytes(recipient.prefix())
      ..string(text);
  }
}

/// Sends text to a channel slot. The radio replies OK; channel messages have
/// no delivery ack.
final class SendChannelText extends RadioCommand {
  const SendChannelText({
    required this.channel,
    required this.text,
    required this.timestamp,
  });

  final int channel;
  final String text;
  final int timestamp;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendChannelText)
      ..u8(TextType.plain.value)
      ..u8(channel)
      ..u32(timestamp)
      ..string(text);
  }
}

/// Sends text to a channel slot limited to [circles] (corridor
/// capable firmware only). The radio replies OK, or "unsupported" on stock firmware.
final class SendChannelTextInArea extends RadioCommand {
  SendChannelTextInArea({
    required this.channel,
    required this.text,
    required this.timestamp,
    required this.circles,
    this.flags = 0,
  }) {
    if (circles.isEmpty || circles.length > maxAreaCircles) {
      throw ArgumentError.value(circles.length, 'circles', '1 to 8');
    }
  }

  final int channel;
  final String text;
  final int timestamp;
  final List<AreaCircle> circles;

  /// [areaFlagFailClosed] and [areaFlagDestination].
  final int flags;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendChannelTextInArea)
      ..u8(TextType.plain.value)
      ..u8(channel)
      ..u32(timestamp)
      ..string(text);
    for (final c in circles) {
      out.u32(c.encode());
    }
    out
      ..u8(circles.length)
      ..u8(flags & (areaFlagFailClosed | areaFlagDestination));
  }
}

/// Asks for the region name area-limited posts use. Answered only by
/// corridor capable firmware.
final class GetAreaRegion extends RadioCommand {
  const GetAreaRegion();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.getAreaRegion);
}

final class GetChannel extends RadioCommand {
  const GetChannel(this.index);

  final int index;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.getChannel)
      ..u8(index);
  }
}

/// Writes a channel slot. An empty name with an all-zero secret clears it.
final class SetChannel extends RadioCommand {
  SetChannel({required this.index, required this.name, required this.secret}) {
    if (secret.length != 16) {
      throw ArgumentError.value(secret.length, 'secret', 'must be 16 bytes');
    }
  }

  final int index;
  final String name;
  final List<int> secret;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setChannel)
      ..u8(index)
      ..fixedString(name, 32)
      ..bytes(secret);
  }
}

/// Changes the LoRa settings. The radio checks the ranges and answers OK or
/// an illegal-argument error.
final class SetRadioParams extends RadioCommand {
  const SetRadioParams({
    required this.frequencyMhz,
    required this.bandwidthKhz,
    required this.spreadingFactor,
    required this.codingRate,
    this.clientRepeat,
  });

  final double frequencyMhz;
  final double bandwidthKhz;
  final int spreadingFactor;

  /// 5 to 8, meaning 4/5 to 4/8.
  final int codingRate;

  /// Firmware v9+: whether this companion also repeats. Left out when null so
  /// older firmware sees the frame it expects.
  final bool? clientRepeat;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setRadioParams)
      ..u32((frequencyMhz * 1000).round())
      ..u32((bandwidthKhz * 1000).round())
      ..u8(spreadingFactor)
      ..u8(codingRate);
    if (clientRepeat case final repeat?) out.u8(repeat ? 1 : 0);
  }
}

final class SetTxPower extends RadioCommand {
  const SetTxPower(this.dbm);

  final int dbm;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setTxPower)
      ..i8(dbm);
  }
}

/// Asks for the radio's own receiver figures: noise floor, the last
/// packet's signal, and airtime so far. Answered with [RadioStats] on
/// firmware that has it.
final class GetRadioStats extends RadioCommand {
  const GetRadioStats();

  @override
  void _write(FrameWriter out) => out
    ..u8(CommandCode.getStats)
    ..u8(StatsGroup.radio);
}

final class GetBatteryAndStorage extends RadioCommand {
  const GetBatteryAndStorage();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.getBatteryAndStorage);
}

/// Adds a contact from a raw advert packet. Answered with OK.
final class ImportContact extends RadioCommand {
  ImportContact(List<int> advert) : advert = Uint8List.fromList(advert);

  final Uint8List advert;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.importContact)
      ..bytes(advert);
  }
}

/// Runs a command on the radio's own command line (firmware 14 and later).
/// Answered with [CliReply].
final class RunCliCommand extends RadioCommand {
  const RunCliCommand(this.text);

  final String text;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.runCliCommand)
      ..string(text);
  }
}

/// Restarts the radio. It sends no reply.
final class Reboot extends RadioCommand {
  const Reboot();

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.reboot)
      ..string('reboot');
  }
}

/// Logs in to a repeater or room server. The result arrives later as a login
/// success or login fail push.
final class SendLogin extends RadioCommand {
  const SendLogin({required this.server, required this.password});

  final PublicKey server;
  final String password;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendLogin)
      ..bytes(server.bytes)
      ..string(password);
  }
}

/// Asks a repeater or room server for its status. The answer arrives later as
/// a status response push.
final class SendStatusRequest extends RadioCommand {
  const SendStatusRequest(this.server);

  final PublicKey server;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendStatusRequest)
      ..bytes(server.bytes);
  }
}

/// Asks a node for its sensor readings, or the connected radio itself when
/// [node] is null. A node answers later with a telemetry push; the radio
/// answers itself straight away with the same push and no other reply.
/// Repeaters and rooms only answer after a login (guest is enough).
final class SendTelemetryRequest extends RadioCommand {
  const SendTelemetryRequest([this.node]);

  final PublicKey? node;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendTelemetryRequest)
      ..bytes(const [0, 0, 0]);
    if (node case final key?) out.bytes(key.bytes);
  }
}

/// Asks whether the radio still holds a logged-in session with a server.
final class HasConnection extends RadioCommand {
  const HasConnection(this.server);

  final PublicKey server;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.hasConnection)
      ..bytes(server.bytes);
  }
}

final class Logout extends RadioCommand {
  const Logout(this.server);

  final PublicKey server;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.logout)
      ..bytes(server.bytes);
  }
}

/// Sets the radio's contact and advert preferences in one go. The firmware
/// reads every field, so send the current value of anything not changing.
final class SetOtherParams extends RadioCommand {
  const SetOtherParams({
    required this.manualAddContacts,
    required this.telemetryModes,
    required this.advertLocationPolicy,
    required this.multiAcks,
  });

  /// When true, new nodes are only added as allowed by [SetAutoAddConfig].
  final bool manualAddContacts;

  /// Two bits each: base, location and environment telemetry sharing.
  final ({int base, int location, int environment}) telemetryModes;

  /// 0 keeps position out of adverts, 1 shares it.
  final int advertLocationPolicy;

  /// Extra ack transmissions for direct messages.
  final int multiAcks;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setOtherParams)
      ..u8(manualAddContacts ? 1 : 0)
      ..u8(
        (telemetryModes.base & 3) |
            ((telemetryModes.location & 3) << 2) |
            ((telemetryModes.environment & 3) << 4),
      )
      ..u8(advertLocationPolicy)
      ..u8(multiAcks);
  }
}

/// Which node types are still added automatically when manual add is on.
final class AutoAddConfig {
  const AutoAddConfig({required this.flags, required this.maxHops});

  static const replaceOldest = 0x01;
  static const companions = 0x02;
  static const repeaters = 0x04;
  static const roomServers = 0x08;
  static const sensors = 0x10;

  final int flags;

  /// 0 for no limit; otherwise only nodes fewer than this many hops away.
  final int maxHops;

  bool has(int flag) => flags & flag != 0;

  AutoAddConfig withFlag(int flag, bool on) =>
      AutoAddConfig(flags: on ? flags | flag : flags & ~flag, maxHops: maxHops);
}

final class GetAutoAddConfig extends RadioCommand {
  const GetAutoAddConfig();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.getAutoAddConfig);
}

final class SetAutoAddConfig extends RadioCommand {
  const SetAutoAddConfig(this.config);

  final AutoAddConfig config;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setAutoAddConfig)
      ..u8(config.flags)
      ..u8(config.maxHops.clamp(0, 64));
  }
}

/// Sends a trace along [hops], a list of node hashes each [hashBytes] long
/// (1, 2 or 4). Each node on the list records how well it heard the trace
/// and passes it on; whoever hears the last one gets a trace data push
/// carrying [tag].
final class SendTracePath extends RadioCommand {
  SendTracePath({
    required this.tag,
    required this.hops,
    required this.hashBytes,
    this.authCode = 0,
  }) {
    if (!const [1, 2, 4].contains(hashBytes)) {
      throw ArgumentError.value(hashBytes, 'hashBytes', 'must be 1, 2 or 4');
    }
    if (hops.isEmpty || hops.any((h) => h.length != hashBytes)) {
      throw ArgumentError.value(hops, 'hops');
    }
  }

  final int tag;
  final int authCode;
  final List<List<int>> hops;
  final int hashBytes;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendTracePath)
      ..u32(tag)
      ..u32(authCode)
      ..u8(switch (hashBytes) {
        1 => 0,
        2 => 1,
        _ => 2,
      });
    for (final hop in hops) {
      out.bytes(hop);
    }
  }
}

/// Sends a contact's own advert out again, to radios in direct range only.
final class ShareContact extends RadioCommand {
  const ShareContact(this.contact);

  final PublicKey contact;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.shareContact)
      ..bytes(contact.bytes);
  }
}

/// Asks for a contact's advert packet, or the radio's own when [contact] is
/// null. Answered with [ExportedContact]; not found when the radio never
/// heard that contact's advert.
final class ExportContact extends RadioCommand {
  const ExportContact([this.contact]);

  final PublicKey? contact;

  @override
  void _write(FrameWriter out) {
    out.u8(CommandCode.exportContact);
    if (contact case final key?) out.bytes(key.bytes);
  }
}

/// Asks for the settings only this board has, such as its GPS. Answered with
/// [CustomSettings].
final class GetCustomSettings extends RadioCommand {
  const GetCustomSettings();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.getCustomSettings);
}

final class SetCustomSetting extends RadioCommand {
  const SetCustomSetting(this.name, this.value);

  final String name;
  final String value;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setCustomSetting)
      ..string('$name:$value');
  }
}

/// Sends [data] to a node as a request. The [SentReply] carries a tag, and
/// the answer comes later as a [BinaryResponse] with the same tag. The radio
/// waits for one answer at a time: another request makes it forget this one.
final class SendBinaryRequest extends RadioCommand {
  SendBinaryRequest(this.node, List<int> data)
    : data = Uint8List.fromList(data) {
    if (data.isEmpty) throw ArgumentError.value(data, 'data', 'is empty');
  }

  final PublicKey node;
  final Uint8List data;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendBinaryRequest)
      ..bytes(node.bytes)
      ..bytes(data);
  }
}

/// Like [SendBinaryRequest], for questions a node answers without a login.
/// From firmware 13 the node needn't be a contact: the radio then asks it
/// directly, with no repeaters between.
final class SendAnonRequest extends RadioCommand {
  SendAnonRequest(this.node, List<int> data) : data = Uint8List.fromList(data) {
    if (data.isEmpty) throw ArgumentError.value(data, 'data', 'is empty');
  }

  final PublicKey node;
  final Uint8List data;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendAnonRequest)
      ..bytes(node.bytes)
      ..bytes(data);
  }
}

/// Floods a question to a contact to learn which way packets travel there
/// and back. The answer is a [PathDiscovered] push.
final class SendPathDiscovery extends RadioCommand {
  const SendPathDiscovery(this.contact);

  final PublicKey contact;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.sendPathDiscovery)
      ..u8(0)
      ..bytes(contact.bytes);
  }
}

/// Asks which frequencies the radio may repeat on. Answered with
/// [RepeatFrequencies].
final class GetRepeatFrequencies extends RadioCommand {
  const GetRepeatFrequencies();

  @override
  void _write(FrameWriter out) => out.u8(CommandCode.getRepeatFrequencies);
}

/// Sets how many bytes each repeater adds to the paths this radio floods,
/// 1 to 3.
final class SetPathHashSize extends RadioCommand {
  SetPathHashSize(this.bytes) {
    if (bytes < 1 || bytes > 3) {
      throw ArgumentError.value(bytes, 'bytes', 'must be 1 to 3');
    }
  }

  final int bytes;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setPathHashMode)
      ..u8(0)
      ..u8(bytes - 1);
  }
}

/// Asks the radio for circles that lead from here to a place, for an
/// area-limited message (corridor capable firmware only). Answered with
/// [AreaRoute].
final class PlanAreaRoute extends RadioCommand {
  const PlanAreaRoute({
    required this.latitude,
    required this.longitude,
    this.wide = false,
  });

  final double latitude;
  final double longitude;

  /// Asks for wider circles, which reach more repeaters on the way.
  final bool wide;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.planAreaRoute)
      ..i32((latitude * 1e6).round())
      ..i32((longitude * 1e6).round())
      ..u8(wide ? 0x02 : 0);
  }
}

/// Sets the region name area-limited messages go out in (corridor
/// capable firmware only). An empty name goes back to the firmware's own.
final class SetAreaRegion extends RadioCommand {
  SetAreaRegion(String name)
    : name = name.startsWith('#') ? name.substring(1) : name {
    if (utf8.encode(this.name).length > maxNameBytes) {
      throw ArgumentError.value(name, 'name', 'too long');
    }
  }

  static const maxNameBytes = 31;

  final String name;

  @override
  void _write(FrameWriter out) {
    out
      ..u8(CommandCode.setAreaRegion)
      ..string(name);
  }
}
