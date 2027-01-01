import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:usb_serial/usb_serial.dart';

import 'serial_radio_link.dart';
import 'usb_identity.dart';
import 'windows_serial.dart';

/// The companion firmware's USB serial speed.
const meshCoreBaudRate = 115200;

/// A USB serial device that may be a radio.
final class UsbRadioPort {
  const UsbRadioPort(this.id, this.label, this._open, [this.identity]);

  /// Where it is now: a device path, or a COM port on Windows. It can be
  /// another one after the device was unplugged.
  final String id;

  /// What to show the user, such as "RAK4631 (RAKwireless)".
  final String label;

  final Future<SerialByteChannel> Function() _open;

  /// What it is, when the system says so.
  final UsbIdentity? identity;
}

/// Why a USB radio can't be used now.
enum UsbProblem {
  /// Not plugged in, or not known for sure to be the one that is.
  gone('The USB radio is not plugged in.'),

  /// Refused by the person or the system, or in use by another program.
  cantOpen('The USB radio could not be opened.'),

  /// Plugged in where the remembered one was, or looking like it, but not it.
  other('Another USB radio is plugged in.');

  const UsbProblem(this.text);

  /// In English, for the connection log.
  final String text;
}

final class UsbUnavailable implements Exception {
  const UsbUnavailable(this.problem, [this.details]);

  final UsbProblem problem;

  /// What the system said.
  final String? details;

  @override
  String toString() =>
      details == null ? problem.text : '${problem.text} $details';
}

/// Lists and opens USB serial ports: on Android through the USB plugin, on
/// macOS and Linux through the serial device files (no plugin, so no LGPL
/// libserialport), and on Windows through the system's own functions. iOS
/// apps can't open USB serial devices.
abstract final class UsbRadioPorts {
  static bool get isSupported =>
      Platform.isAndroid ||
      Platform.isMacOS ||
      Platform.isLinux ||
      Platform.isWindows;

  static Future<List<UsbRadioPort>> list() async {
    if (Platform.isAndroid) return _androidPorts();
    if (Platform.isMacOS || Platform.isLinux) return _ttyPorts();
    if (Platform.isWindows) return _comPorts();
    return const [];
  }

  static List<UsbRadioPort> _comPorts() => [
    for (final name in windowsComPorts())
      UsbRadioPort(name, ttyLabel(name), () async {
        final channel = await openWindowsPort(name, meshCoreBaudRate);
        return channel ?? (throw const UsbUnavailable(UsbProblem.cantOpen));
      }),
  ];

  /// The one of the devices plugged in that was remembered with [id] and
  /// [identity], or null.
  static Future<UsbRadioPort?> find(
    String id,
    UsbIdentity? identity, {
    Future<List<UsbRadioPort>> Function() list = list,
  }) async {
    final ports = await list();
    final found = findUsb(
      [for (final p in ports) (id: p.id, identity: p.identity)],
      (id: id, identity: identity),
    );
    return found == null ? null : ports[found];
  }

  static Future<List<UsbRadioPort>> _ttyPorts() async {
    final names = <String>[];
    try {
      await for (final e in Directory('/dev').list()) {
        final name = e.path.split('/').last;
        if (isRadioTty(name)) names.add(name);
      }
    } on FileSystemException {
      return const [];
    }
    names.sort();
    final known = names.isEmpty
        ? const <String, UsbIdentity>{}
        : await _ttyIdentities(names);
    return [
      for (final name in names)
        UsbRadioPort(
          '/dev/$name',
          ttyLabel(name),
          () => _TtyChannel.open('/dev/$name'),
          known['/dev/$name'],
        ),
    ];
  }

  /// What the devices behind the ports [names] are, by path. A port that
  /// can't be looked up is left out, and found again by its name.
  static Future<Map<String, UsbIdentity>> _ttyIdentities(
    List<String> names,
  ) async {
    try {
      if (Platform.isMacOS) {
        final said = await Process.run('/usr/sbin/ioreg', const [
          ...['-r', '-c', 'IOUSBHostDevice', '-l', '-w', '0'],
        ]).timeout(const Duration(seconds: 3));
        return usbIdentitiesFromIoreg('${said.stdout}');
      }
      return {
        for (final name in names)
          '/dev/$name': ?await linuxUsbIdentity('/sys/class/tty/$name/device'),
      };
    } on Object {
      return const {};
    }
  }

  /// Opens [port] at the MeshCore baud rate and returns a link over it.
  static Future<SerialRadioLink> connect(UsbRadioPort port) async {
    final channel = await port._open();
    return SerialRadioLink(channel);
  }

  static Future<List<UsbRadioPort>> _androidPorts() async {
    final devices = await UsbSerial.listDevices();
    return [
      for (final device in devices)
        UsbRadioPort(
          device.deviceName,
          _label(
            device.productName,
            device.manufacturerName,
            device.deviceName,
          ),
          () => _AndroidUsbChannel.open(device),
          switch ((device.vid, device.pid)) {
            (final maker?, final product?) => UsbIdentity(
              maker: maker,
              product: product,
              serial: device.serial,
            ),
            _ => null,
          },
        ),
    ];
  }

  static String _label(String? product, String? maker, String fallback) {
    if (product == null || product.isEmpty) return fallback;
    if (maker == null || maker.isEmpty) return product;
    return '$product ($maker)';
  }
}

// Line settings: DTR on so boards with native USB
// (nRF52, ESP32-S3) start sending, RTS off so boards with an auto-reset
// circuit (classic ESP32) aren't held in reset.

final class _AndroidUsbChannel implements SerialByteChannel {
  _AndroidUsbChannel(this._port, this._device) {
    _detach = UsbSerial.usbEventStream?.listen((event) {
      if (event.event == UsbEvent.ACTION_USB_DETACHED &&
          event.device?.deviceName == _device.deviceName) {
        unawaited(close());
      }
    });
    _input = _port.inputStream!.listen(
      _bytes.add,
      onError: _bytes.addError,
      onDone: close,
    );
  }

  static Future<_AndroidUsbChannel> open(UsbDevice device) async {
    final UsbPort? port;
    try {
      port = await device.create();
    } on PlatformException catch (e) {
      throw UsbUnavailable(UsbProblem.cantOpen, e.message);
    }
    if (port == null || !await port.open()) {
      throw const UsbUnavailable(UsbProblem.cantOpen);
    }
    await port.setPortParameters(
      meshCoreBaudRate,
      UsbPort.DATABITS_8,
      UsbPort.STOPBITS_1,
      UsbPort.PARITY_NONE,
    );
    await port.setFlowControl(UsbPort.FLOW_CONTROL_OFF);
    await port.setDTR(true);
    await port.setRTS(false);
    return _AndroidUsbChannel(port, device);
  }

  final UsbPort _port;
  final UsbDevice _device;
  final _bytes = StreamController<Uint8List>();
  StreamSubscription<UsbEvent>? _detach;
  late final StreamSubscription<Uint8List> _input;
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _bytes.stream;

  @override
  Future<void> write(Uint8List bytes) => _port.write(bytes);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _detach?.cancel();
    await _input.cancel();
    await _port.close();
    await _bytes.close();
  }
}

/// Whether device file [name] is a USB serial port a radio could be on.
/// Bluetooth and debug ports are left out.
bool isRadioTty(String name) => RegExp(
  r'^(cu\.(usbmodem|usbserial|SLAB_USBtoUART|wchusbserial)|ttyACM|ttyUSB)',
).hasMatch(name);

/// The USB device that the folder [path] of Linux' `/sys` belongs to, or
/// null. The numbers stand in the device's own folder, which is one of those
/// around that of the port.
Future<UsbIdentity?> linuxUsbIdentity(String path) async {
  try {
    var folder = Directory(await Directory(path).resolveSymbolicLinks());
    for (var up = 0; up < 5; up++, folder = folder.parent) {
      Future<String?> read(String name) async {
        final file = File('${folder.path}/$name');
        return await file.exists() ? (await file.readAsString()).trim() : null;
      }

      final maker = int.tryParse(await read('idVendor') ?? '', radix: 16);
      final product = int.tryParse(await read('idProduct') ?? '', radix: 16);
      if (maker == null || product == null) continue;
      final serial = await read('serial');
      return UsbIdentity(
        maker: maker,
        product: product,
        serial: serial == null || serial.isEmpty ? null : serial,
      );
    }
  } on FileSystemException {
    // It may have been unplugged just now.
  }
  return null;
}

/// "USB serial (usbmodem14101)" for [name].
String ttyLabel(String name) =>
    'USB serial (${name.replaceFirst(RegExp(r'^cu\.'), '')})';

/// The `stty` arguments that set [path] to the radio's speed with no line
/// processing, so binary frames pass through untouched.
List<String> sttyArgs(String path, {required bool macOS}) => [
  macOS ? '-f' : '-F',
  path,
  '$meshCoreBaudRate',
  'raw',
  '-echo',
  'clocal',
  'min',
  '1',
  'time',
  '0',
];

/// This account may not open serial ports, which most Linux systems allow
/// only for one group of accounts.
final class SerialPortNotAllowed implements Exception {
  const SerialPortNotAllowed(this.path);

  final String path;

  @override
  String toString() => 'Not allowed to open $path';
}

/// Whether [message], from the system, says that a port may not be opened.
bool isPortRefusal(String message) =>
    message.toLowerCase().contains('permission denied');

/// A serial port on macOS or Linux, through its device file.
final class _TtyChannel implements SerialByteChannel {
  _TtyChannel(this._writer, Stream<List<int>> reads) {
    _sub = reads.listen(
      (chunk) => _bytes.add(Uint8List.fromList(chunk)),
      onError: (Object e) => unawaited(close()),
      onDone: () => unawaited(close()),
    );
  }

  static Future<SerialByteChannel> open(String path) async {
    final stty = await Process.run(
      'stty',
      sttyArgs(path, macOS: Platform.isMacOS),
      // Its messages in English, whatever the system's language.
      environment: const {'LC_ALL': 'C'},
    );
    if (stty.exitCode != 0) {
      if (isPortRefusal('${stty.stderr}')) throw SerialPortNotAllowed(path);
      throw UsbUnavailable(UsbProblem.cantOpen, '${stty.stderr}'.trim());
    }
    final RandomAccessFile writer;
    try {
      writer = await File(path).open(mode: FileMode.writeOnlyAppend);
    } on FileSystemException catch (e) {
      throw UsbUnavailable(UsbProblem.cantOpen, '$e');
    }
    return _TtyChannel(writer, File(path).openRead());
  }

  final RandomAccessFile _writer;
  final _bytes = StreamController<Uint8List>();
  late final StreamSubscription<List<int>> _sub;
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _bytes.stream;

  @override
  Future<void> write(Uint8List bytes) async {
    await _writer.writeFrom(bytes);
    await _writer.flush();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub.cancel();
    await _writer.close();
    await _bytes.close();
  }
}
