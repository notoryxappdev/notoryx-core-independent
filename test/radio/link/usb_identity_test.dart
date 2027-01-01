import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/radio/radio.dart';

UsbIdentity _device(String? serial, {int maker = 1, int product = 2}) =>
    UsbIdentity(maker: maker, product: product, serial: serial);

void main() {
  group('a remembered USB radio', () {
    test('is found in another place by its serial number', () {
      expect(
        findUsb(
          [
            (id: 'a', identity: _device('1')),
            (id: 'b', identity: _device('2')),
          ],
          (id: 'old', identity: _device('2')),
        ),
        1,
      );
    });

    test('is not mistaken for another of the same make in its place', () {
      expect(
        findUsb(
          [(id: 'a', identity: _device('1'))],
          (id: 'a', identity: _device('2')),
        ),
        isNull,
      );
    });

    test('is found before the phone tells its serial number', () {
      expect(
        findUsb(
          [(id: 'b', identity: _device(null))],
          (id: 'a', identity: _device('2')),
        ),
        0,
      );
    });

    test('is not guessed among two that look the same', () {
      final two = [
        (id: 'b', identity: _device(null)),
        (id: 'c', identity: _device(null)),
      ];
      expect(findUsb(two, (id: 'a', identity: _device('2'))), isNull);
      expect(findUsb(two, (id: 'a', identity: _device(null))), isNull);
      expect(findUsb(two, (id: 'c', identity: _device(null))), 1);
    });

    test('saved by an earlier version is found by its place', () {
      final there = [
        (id: 'a', identity: _device('1')),
        (id: 'b', identity: null),
      ];
      expect(findUsb(there, (id: 'a', identity: null)), 0);
      expect(findUsb(there, (id: 'b', identity: null)), 1);
      expect(findUsb(there, (id: 'c', identity: null)), isNull);
    });

    test('is found by its place when the system no longer names it', () {
      expect(
        findUsb([(id: 'a', identity: null)], (id: 'a', identity: _device('1'))),
        0,
      );
    });
  });

  test('macOS: each port gets the numbers of its own device', () {
    final found = usbIdentitiesFromIoreg('''
+-o Radio One@14100000  <class IOUSBHostDevice, id 0x1, registered>
  | {
  |   "idVendor" = 9114
  |   "idProduct" = 32809
  |   "USB Serial Number" = "AB12"
  | }
  | 
  +-o CDC@1  <class IOUSBHostInterface, id 0x2, registered>
    | {
    |   "idVendor" = 7
    | }
    +-o IOSerialBSDClient  <class IOSerialBSDClient, id 0x3, registered>
        {
          "IOCalloutDevice" = "/dev/cu.usbmodem1"
        }

+-o Bridge@14200000  <class IOUSBHostDevice, id 0x4, registered>
  | {
  |   "idProduct" = 60000
  |   "idVendor" = 4292
  | }
  +-o IOSerialBSDClient  <class IOSerialBSDClient, id 0x5, registered>
      {
        "IOCalloutDevice" = "/dev/cu.usbserial-2"
      }
''');
    expect(found, {
      '/dev/cu.usbmodem1': _device('AB12', maker: 9114, product: 32809),
      '/dev/cu.usbserial-2': _device(null, maker: 4292, product: 60000),
    });
  });

  test(
    'Linux: the numbers stand in a folder around that of the port',
    () async {
      final root = await Directory.systemTemp.createTemp('nx_usb');
      addTearDown(() => root.delete(recursive: true));
      final device = Directory('${root.path}/1-2');
      final port = await Directory('${device.path}/1-2:1.0/ttyUSB0')
          .create(recursive: true);
      for (final (name, text) in [
        ('idVendor', '10c4\n'),
        ('idProduct', 'ea60\n'),
        ('serial', '0001\n'),
      ]) {
        await File('${device.path}/$name').writeAsString(text);
      }
      final link = await Link('${root.path}/device').create(port.path);
      expect(
        await linuxUsbIdentity(link.path),
        _device('0001', maker: 0x10c4, product: 0xea60),
      );
      expect(await linuxUsbIdentity('${root.path}/none'), isNull);
    },
  );
}
