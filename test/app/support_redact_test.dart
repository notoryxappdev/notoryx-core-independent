// What a support file must never hold, and what it should keep.
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/support_file.dart' show cleanLog;
import 'package:notoryx_core/app/support_redact.dart';

void main() {
  final plain = SupportRedactor();
  final named = SupportRedactor(
    names: ['Ridge Relay', 'Ridge', 'Sam', '山田', '🦊', 'a', 'Base.1'],
    secrets: ['basecamp'],
  );

  test('names go as whole words, whatever the case, and keep one number', () {
    final first = named.clean('ping from Ridge Relay');
    expect(first, matches(r'^ping from node-\d+$'));
    expect(named.clean('ping from RIDGE  relay'), first);
    expect(named.clean('Sam, sam; SAM!'), 'node-4, node-4; node-4!');
    // "Ridge" on its own is another node.
    expect(named.clean('ping from Ridge'), isNot(first));
  });

  test('a name inside another word is left alone', () {
    expect(named.clean('same sample, Samuel'), 'same sample, Samuel');
    expect(named.clean('partridges'), 'partridges');
    expect(named.clean('ßsam samé'), 'ßsam samé');
  });

  test('names in every kind of writing go', () {
    expect(named.clean('from 山田さん'), isNot(contains('山田')));
    expect(named.clean('hi🦊there'), isNot(contains('🦊')));
    expect(named.clean('(Base.1)'), isNot(contains('Base')));
    expect(named.clean('MeshCore-Sam'), isNot(contains('Sam')));
    // One letter says nothing.
    expect(named.clean('a radio'), 'a radio');
  });

  test('what the log calls a radio goes, known or not', () {
    for (final line in [
      'state: connected to Old Name',
      'state: connecting to Old Name',
      'state: reconnecting to Old Name',
      'state: viewing saved data of Old Name',
      'connect tapped: Old Name',
      'opening Old Name',
      'last radio Old Name: auto-connect is off',
      'link dropped while connected to Old Name',
    ]) {
      final clean = plain.clean(line);
      expect(clean, isNot(contains('Old')), reason: line);
      expect(clean, isNot(contains('Name')), reason: line);
    }
    expect(plain.clean('last radio X9: auto-connect is off'), endsWith('off'));
  });

  test('keys and hex go, however they are written', () {
    for (final secret in [
      'a1b2c3d4',
      '0xA1B2C3D4E5F6',
      'a1:b2:c3:d4',
      'a1 b2 c3 d4 e5',
      'a1-b2-c3-d4-e5-f6',
      'a1b2c3',
      '6e400001-b5a3-f393-e0a9-e50e24dcca9e',
      'c2VjcmV0a2V5c2VjcmV0a2V5c2VjcmV0',
      '35227090',
    ]) {
      final clean = plain.clean('about $secret here');
      expect(clean, startsWith('about ['), reason: secret);
      expect(clean, endsWith('] here'), reason: clean);
    }
  });

  test('every way to write a place goes', () {
    for (final place in [
      '35.22709, -80.84313',
      '35.22709',
      '-80.84',
      '35.2 -80.8',
      '35.2, -80.8',
      '35,22709',
      '35°13′37″N',
      '35.2271° N',
      '35 N',
      '80.8 W',
      '17S NV 14250 98120',
      '17SNV1425098120',
      '17S 514250 3898120',
      'FM05qe',
      'geo:35.22709,-80.84313',
    ]) {
      final clean = plain.clean('at $place');
      expect(clean, isNot(matches(r'\d')), reason: '$place gave $clean');
    }
    expect(plain.clean('lat 35 lon -80'), isNot(matches(r'\d')));
    expect(plain.clean('latitude=35'), isNot(matches(r'\d')));
  });

  test('addresses and host names go', () {
    for (final address in [
      '192.168.1.50',
      '192.168.1.50:5000',
      'fe80::1ff:fe23:4567:890a',
      '2001:db8:0:0:0:0:0:1',
      '::1',
      'aa:bb:cc:dd:ee:ff',
      'radio.local',
      'broker.example.net:8883',
      'radiobase:5000',
      'localhost',
      'https://example.org/a?key=1',
      'mqtt://10.0.0.2',
      'sam@example.org',
      '/Users/sam/Library/mesh.sqlite',
      r'C:\Users\sam\mesh.sqlite',
    ]) {
      expect(
        plain.clean('to $address now'),
        'to ${Hidden.address} now',
        reason: address,
      );
    }
    expect(
      plain.clean(
        "SocketException: Failed host lookup: 'camp', address = camp, port = 5",
      ),
      isNot(contains('camp')),
    );
    expect(named.clean('trying Basecamp'), 'trying ${Hidden.address}');
  });

  test('passwords go, to the end of the line', () {
    for (final line in [
      'password hunter two',
      'set guest.password hunter two',
      'guest_password=hunter two',
      'PIN 2580 hunter',
      'login hunter',
      'api_key: hunter',
      'token hunter',
    ]) {
      expect(plain.clean(line), isNot(contains('hunter')), reason: line);
      expect(plain.clean(line), isNot(contains('2580')), reason: line);
    }
    expect(plain.clean('pinned the map'), 'pinned the map');
  });

  test('the text of messages goes, in quotes or in an error', () {
    for (final line in [
      'waiting message: Invalid argument (text): too long: "meet me at dawn"',
      r'bad: "meet \"me\" at dawn"',
      "bad: 'meet me at dawn'",
      'bad: “meet me at dawn”',
      'bad: "meet me at dawn',
      'FormatException: Unexpected character\nmeet me at dawn\n^',
      'SqliteException(1), Causing statement: INSERT, parameters: 1, meet dawn',
    ]) {
      final clean = plain.clean(line);
      expect(clean, isNot(contains('meet')), reason: clean);
      expect(clean, isNot(contains('dawn')), reason: clean);
    }
  });

  test('what helps with a problem stays', () {
    for (final line in [
      'BLE MTU 247',
      'next try in 15 s',
      'app started',
      'connect failed: RadioTimeout: AppStart',
      'reconnect failed: The radio did not answer.',
      "the radio didn't answer, it doesn't matter",
      'started at 12:30:45',
      'TimeoutException after 0:00:15.000000: Future not completed',
      'firmware v1.18, battery 4.01 V, 910.525 MHz, SNR -5.25',
      'try 12 of 300 after 1.25 s, 1500 packets, build 59',
      'made on 2026-12-31 with 0.1.0-test.59',
      'connected over Wi-Fi (TCP)',
      'firmware v1.18.0, 14 channels, SNR 5.2',
    ]) {
      expect(plain.clean(line), line);
    }
  });

  test('a name goes whole, whatever else is in it', () {
    final r = SupportRedactor(
      names: [
        'Bob Smith',
        'Bob "Fox" Smith',
        'Ridge Relay',
        'Relay North',
        'Den 35.2271',
        '35',
        '192',
        "Sam's/base/two",
      ],
      secrets: ['bob', 'ridge'],
    );
    for (final (line, parts) in [
      ('heard Bob Smith twice', ['Bob', 'Smith']),
      ('heard Bob "Fox" Smith twice', ['Bob', 'Fox', 'Smith']),
      ('heard Ridge Relay twice', ['Ridge', 'Relay']),
      ('heard Ridge Relay North twice', ['Ridge', 'Relay', 'North']),
      ('heard Den 35.2271 twice', ['Den', '35', '2271']),
      ("heard Sam's/base/two twice", ['Sam', 'base', 'two']),
      // A name that is a part of something else private.
      ('heard 35.2271, -80.8431 twice', ['2271', '8431']),
      ('heard 192.168.4.20 twice', ['168', '.4']),
      ('heard Bob\nSmith', ['Bob', 'Smith']),
    ]) {
      final clean = r.clean(line);
      expect(clean, startsWith('heard '), reason: clean);
      for (final part in parts) {
        expect(clean, isNot(contains(part)), reason: '$line gave $clean');
      }
    }
    // Known by its name, not as a password or an address.
    expect(r.clean('heard Bob Smith twice'), matches(r'^heard node-\d twice$'));
  });

  test('phone numbers, short IDs and Wi-Fi names go', () {
    for (final secret in [
      '+1 704-555-0123',
      '(704) 555-0123',
      '704.555.0123',
      '+44 20 7946 0958',
      '020 7946 0958',
      '3F2A',
      'a1b2c',
      'deadbe',
      '35,227; -80,843',
      '35,22 -80,84',
      r'C:\Users\Sam Hill\AppData\mesh.sqlite',
      r'C:\My files\Sam Hill.db',
      '/Volumes/Sam Hill/mesh.sqlite',
    ]) {
      final clean = plain.clean('about $secret here');
      expect(clean, matches(r'^about \[[a-z]+ hidden\] here$'), reason: secret);
    }
    for (final line in ['SSID Hill House', 'wifi name: Hill House']) {
      expect(plain.clean(line), isNot(contains('H')), reason: line);
    }
  });

  test('a real log keeps what helps and loses what is private', () {
    final log = [
      '2026-12-31T09:15:02  app started',
      '2026-12-31T09:15:02  state: reconnecting to MeshCore-Hill House',
      '2026-12-31T09:15:02  opening MeshCore-Hill House',
      '2026-12-31T09:15:02  BLE connecting to C1:22:33:44:55:66',
      '2026-12-31T09:15:22  reconnect failed: TimeoutException after '
          '0:00:20.000000: Future not completed',
      '2026-12-31T09:15:22  next try in 15 s',
      '2026-12-31T09:15:40  BLE MTU 247',
      '2026-12-31T09:15:41  state: connected to Hill House',
      '2026-12-31T09:20:10  MQTT: SocketException: Connection refused '
          '(OS Error: Connection refused, errno = 111), address = hilltop, '
          'port = 50412',
      '2026-12-31T09:21:00  waiting message: RadioTimeout: SendText',
      '2026-12-31T09:22:00  update check: ClientException: Failed host lookup, '
          'uri=https://example.org/x?lat=35.2',
      '2026-12-31T09:23:00  wardrive: 3 cut short, kept',
    ];
    expect(cleanLog(log, names: ['Hill House'], secrets: ['hilltop']), [
      '2026-12-31T09:15:02  app started',
      '2026-12-31T09:15:02  state: reconnecting to node-2',
      '2026-12-31T09:15:02  opening node-2',
      '2026-12-31T09:15:02  BLE connecting to node-3',
      '2026-12-31T09:15:22  reconnect failed: TimeoutException after '
          '0:00:20.000000: Future not completed',
      '2026-12-31T09:15:22  next try in 15 s',
      '2026-12-31T09:15:40  BLE MTU 247',
      '2026-12-31T09:15:41  state: connected to node-1',
      '2026-12-31T09:20:10  MQTT: SocketException: Connection refused '
          '(OS Error: Connection refused, errno = 111), address = '
          '[address hidden], port = 50412',
      '2026-12-31T09:21:00  waiting message: RadioTimeout: SendText',
      '2026-12-31T09:22:00  update check: ClientException: Failed host lookup, '
          'uri=[address hidden]',
      '2026-12-31T09:23:00  wardrive: 3 cut short, kept',
    ]);
  });
}
