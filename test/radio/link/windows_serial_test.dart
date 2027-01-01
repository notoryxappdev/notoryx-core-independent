import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/radio/link/serial_radio_link.dart';
import 'package:notoryx_core/radio/link/windows_serial.dart';

/// Gives back what is written to it. A 0 breaks it, and a 1 pulls it out.
class _Echo implements OpenSerialPort {
  final _waiting = <Uint8List>[];
  bool _gone = false;

  @override
  Uint8List? read() => _gone
      ? null
      : _waiting.isEmpty
      ? Uint8List(0)
      : _waiting.removeAt(0);

  @override
  bool write(Uint8List bytes) {
    if (bytes.first == 0) return false;
    if (bytes.first == 1) {
      _gone = true;
    } else {
      _waiting.add(bytes);
    }
    return true;
  }

  @override
  void close() {}
}

void _serveEcho(PortStart start) => pumpPort(_Echo(), start.$1);

void _serveNothing(PortStart start) {}

void main() {
  test('only COM ports that aren’t Bluetooth are offered, in order', () {
    const devices = {
      'COM10': r'\Device\USBSER000',
      'COM3': r'\Device\Silabser0',
      'COM4': r'\Device\BthModem0',
      'PhysicalDrive0': r'\Device\Harddisk0',
      'COMMAND': r'\Device\Other',
    };
    expect(radioComPorts(devices.keys, (n) => devices[n]), ['COM3', 'COM10']);
  });

  test('a list of names from Windows is taken apart', () {
    expect(splitNames('COM3\u0000NUL\u0000\u0000'.codeUnits), ['COM3', 'NUL']);
    expect(splitNames(const []), isEmpty);
  });

  test('a port is set to 115200 8N1 with DTR on and no flow control', () {
    final data = ByteData.sublistView(portSettings(115200));
    expect(data.lengthInBytes, 28);
    expect(data.getUint32(0, Endian.little), 28);
    expect(data.getUint32(4, Endian.little), 115200);
    expect(data.getUint32(8, Endian.little), 0x11);
    expect([for (var i = 18; i < 21; i++) data.getUint8(i)], [8, 0, 0]);
    expect(data.getUint8(21), isNot(data.getUint8(22)));
  });

  test('reading never waits, and writing gives up in the end', () {
    final data = ByteData.sublistView(portTimeouts(const Duration(seconds: 2)));
    expect(
      [for (var i = 0; i < 20; i += 4) data.getUint32(i, Endian.little)],
      [0xffffffff, 0, 0, 0, 2000],
    );
  });

  group('a port in an isolate of its own', () {
    Future<(List<int>, Future<void>, SerialByteChannel)> open() async {
      final channel = (await openInIsolate(_serveEcho, 'COM3', 115200))!;
      final got = <int>[];
      final over = channel.input.forEach(got.addAll);
      return (got, over, channel);
    }

    test('carries bytes both ways in order, then closes', () async {
      final (got, over, channel) = await open();
      await channel.write(Uint8List.fromList([5, 6]));
      await channel.write(Uint8List.fromList([7]));
      while (got.length < 3) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(got, [5, 6, 7]);
      await channel.close();
      await over;
      await expectLater(
        channel.write(Uint8List.fromList([8])),
        throwsA(isA<SerialWriteFailed>()),
      );
    });

    test('ends when the cable is pulled', () async {
      final (_, over, channel) = await open();
      await channel.write(Uint8List.fromList([1]));
      await over;
      await channel.close();
    });

    test('ends when it won’t take what is written', () async {
      final (_, over, channel) = await open();
      await expectLater(
        channel.write(Uint8List.fromList([0])),
        throwsA(isA<SerialWriteFailed>()),
      );
      await over;
    });

    test('that can’t be opened gives nothing', () async {
      expect(await openInIsolate(_serveNothing, 'COM3', 115200), isNull);
    });
  });

  test('the pump closes the port only once', () {
    var closed = 0;
    SerialPump(_Echo(), onBytes: (_) {}, onClosed: () => closed++)
      ..close()
      ..close();
    expect(closed, 1);
  });
}
