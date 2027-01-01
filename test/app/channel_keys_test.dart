import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/channel_keys.dart';
import 'package:notoryx_core/radio/radio.dart' show toHex;

void main() {
  const key = '00112233445566778899aabbccddeeff';

  test('reads a key however it is spaced', () {
    for (final text in [
      key,
      key.toUpperCase(),
      ' 00112233 44556677\n8899aabb ccddeeff ',
      '00:11:22:33:44:55:66:77:88:99:aa:bb:cc:dd:ee:ff',
    ]) {
      expect(toHex(parseChannelKey(text)!), key, reason: text);
    }
  });

  test('refuses what is not a whole key, and the empty one', () {
    for (final text in ['', key.substring(1), '${key}0', 'g' * 32, '0' * 32]) {
      expect(parseChannelKey(text), isNull, reason: text);
    }
  });
}
