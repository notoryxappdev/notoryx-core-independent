// What a support file must never hold, and what it should keep.
import 'package:flutter_test/flutter_test.dart';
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
      'firmware v1.18.0, 14 channels, SNR 5.2',
    ]) {
      expect(plain.clean(line), line);
    }
  });
}
