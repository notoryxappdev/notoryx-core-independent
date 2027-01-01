import 'dart:async';

import '../radio/radio.dart';

/// A way to reach a radio, as listed on the connect screen. Targets can be
/// saved with [toJson] and restored with [RadioTarget.fromJson] so the app
/// can reconnect to the last radio.
sealed class RadioTarget {
  const RadioTarget();

  String get label;

  Map<String, Object?> toJson();

  /// Restores a saved target, or null if [json] isn't one.
  static RadioTarget? fromJson(Map<String, Object?> json) {
    final label = json['label'];
    return switch (json['kind']) {
      'ble' when json['id'] is String && label is String => BleTarget(
        deviceId: json['id']! as String,
        label: label,
      ),
      'usb' when json['id'] is String && label is String => UsbTarget.saved(
        id: json['id']! as String,
        label: label,
        identity: UsbIdentity.fromJson(json),
      ),
      'tcp' when json['host'] is String && json['port'] is int => TcpTarget(
        host: json['host']! as String,
        port: json['port']! as int,
      ),
      _ => null,
    };
  }
}

final class BleTarget extends RadioTarget {
  const BleTarget({
    required this.deviceId,
    required this.label,
    this.rssi,
    this.isMeshCore = true,
  });

  final String deviceId;
  @override
  final String label;
  final int? rssi;
  final bool isMeshCore;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'ble',
    'id': deviceId,
    'label': label,
  };
}

final class UsbTarget extends RadioTarget {
  UsbTarget(UsbRadioPort this.port)
    : id = port.id,
      label = port.label,
      identity = port.identity;

  /// A USB device remembered from before; it's looked up again by [identity]
  /// or, without one, by [id] when connecting, since the port object doesn't
  /// survive a restart.
  const UsbTarget.saved({required this.id, required this.label, this.identity})
    : port = null;

  final String id;
  @override
  final String label;
  final UsbRadioPort? port;

  /// Maker, product and serial number. What was saved by an earlier version
  /// has none.
  final UsbIdentity? identity;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'usb',
    'id': id,
    'label': label,
    ...?identity?.toJson(),
  };
}

final class TcpTarget extends RadioTarget {
  const TcpTarget({required this.host, this.port = 5000});

  final String host;
  final int port;

  @override
  String get label => '$host:$port';

  @override
  Map<String, Object?> toJson() => {'kind': 'tcp', 'host': host, 'port': port};
}

/// The pretend radio of the demo. Never restored by [RadioTarget.fromJson],
/// so it can't become the radio the app goes back to.
final class DemoTarget extends RadioTarget {
  const DemoTarget();

  @override
  String get label => 'Demo';

  @override
  Map<String, Object?> toJson() => {'kind': 'demo'};
}

/// Finds radios and opens links to them. The app uses [DeviceRadioConnector];
/// tests swap in a fake.
abstract interface class RadioConnector {
  bool get supportsUsb;

  /// With [all], every Bluetooth device nearby, not just MeshCore radios.
  Stream<BleTarget> scanBluetooth({bool all = false});

  Future<List<UsbTarget>> listUsb();

  Future<RadioLink> open(RadioTarget target);
}

/// A connector that can say more about a radio once it is connected.
abstract interface class TargetKeeper {
  /// How to find the radio at [target] again. A USB device may only tell its
  /// serial number after it was opened, and what an earlier version saved
  /// says nothing but where it was.
  Future<RadioTarget> toKeep(RadioTarget target);
}

/// Whether the radio with key [now] is another than the one remembered with
/// [known] at [target]. Only asked on USB, where radios of the same make can
/// look the same: some have no serial number, and some all the same one.
bool isOtherUsbRadio(RadioTarget target, Set<String?> known, String now) =>
    target is UsbTarget &&
    (target.identity?.serial?.length ?? 0) <= 4 &&
    !known.contains(now);

/// How to find the radio at [target] again, as well as [connector] can say.
Future<RadioTarget> targetToKeep(
  RadioConnector connector,
  RadioTarget target,
) async {
  if (connector is! TargetKeeper) return target;
  try {
    return await (connector as TargetKeeper).toKeep(target);
  } on Object {
    return target;
  }
}

final class DeviceRadioConnector implements RadioConnector, TargetKeeper {
  const DeviceRadioConnector({this.log, this.usbPorts = UsbRadioPorts.list});

  /// Where link-level events go, for the connection log.
  final void Function(String message)? log;

  /// The USB devices plugged in now. Tests replace this.
  final Future<List<UsbRadioPort>> Function() usbPorts;

  @override
  bool get supportsUsb => UsbRadioPorts.isSupported;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) =>
      BleRadioScanner.scan(all: all).map(
        (r) => BleTarget(
          deviceId: r.deviceId,
          label: r.name,
          rssi: r.rssi,
          isMeshCore: r.isMeshCore,
        ),
      );

  @override
  Future<List<UsbTarget>> listUsb() async => [
    for (final port in await usbPorts()) UsbTarget(port),
  ];

  @override
  Future<RadioLink> open(RadioTarget target) => switch (target) {
    BleTarget(:final deviceId) => _openBle(deviceId),
    // Looked up again each time: it may have been unplugged since.
    UsbTarget(:final id, :final identity) => _openUsb(id, identity),
    TcpTarget(:final host, :final port) => TcpRadioLink.connect(
      host,
      port: port,
    ),
    // Only the demo's own connector opens it.
    DemoTarget() => throw const LinkClosedException('the demo is not running'),
  };

  /// Connects straight away when the system still knows the radio. After a
  /// restart it may not, so scan briefly for it and try once more.
  Future<RadioLink> _openBle(String deviceId) async {
    try {
      return await BleRadioLink.connect(deviceId, log: log);
    } on Object catch (error) {
      log?.call('BLE connect failed ($error); scanning for the radio');
      await BleRadioScanner.scan(duration: const Duration(seconds: 8))
          .firstWhere((r) => r.deviceId == deviceId)
          .timeout(const Duration(seconds: 9));
      log?.call('BLE radio seen again; retrying');
      return BleRadioLink.connect(deviceId, log: log);
    }
  }

  Future<RadioLink> _openUsb(String id, UsbIdentity? identity) async {
    final port = await UsbRadioPorts.find(id, identity, list: usbPorts);
    if (port == null) throw const UsbUnavailable(UsbProblem.gone);
    final link = await UsbRadioPorts.connect(port);
    if (identity?.serial == null || port.identity?.serial != null) return link;
    // Android tells the serial number only now that the device may be used.
    try {
      final now = (await usbPorts()).where((p) => p.id == port.id).firstOrNull;
      if (isAnotherUsb(identity, now?.identity)) {
        throw const UsbUnavailable(UsbProblem.gone);
      }
    } on Object {
      await link.close();
      rethrow;
    }
    return link;
  }

  @override
  Future<RadioTarget> toKeep(RadioTarget target) async {
    if (target is! UsbTarget) return target;
    final port = await UsbRadioPorts.find(
      target.id,
      target.identity,
      list: usbPorts,
    );
    return port?.identity == null ? target : UsbTarget(port!);
  }
}
