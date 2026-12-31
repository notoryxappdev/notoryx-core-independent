import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/key_maker.dart';

BigInt number(List<int> bytes) =>
    bytes.reversed.fold(BigInt.zero, (a, b) => (a << 8) | BigInt.from(b));

Uint8List bytesOf(BigInt v) => Uint8List.fromList([
  for (var i = 0; i < 32; i++) ((v >> (8 * i)) & BigInt.from(0xFF)).toInt(),
]);

/// Signs the way a radio does with a 64 byte private key.
Uint8List sign(NodeKeys keys, List<int> message) {
  final order =
      (BigInt.one << 252) +
      BigInt.parse('27742317777372353535851937790883648493');
  final secret = number(keys.privateKey.sublist(0, 32));
  final r =
      number(
        sha512.convert([...keys.privateKey.sublist(32), ...message]).bytes,
      ) %
      order;
  final point = publicKeyFor(bytesOf(r));
  final k =
      number(
        sha512.convert([...point, ...keys.publicKey, ...message]).bytes,
      ) %
      order;
  return Uint8List.fromList([...point, ...bytesOf((r + k * secret) % order)]);
}

void main() {
  test('public keys match the usual way of making them', () {
    final random = math.Random(1);
    for (var i = 0; i < 6; i++) {
      final seed = Uint8List.fromList([
        for (var j = 0; j < 32; j++) random.nextInt(256),
      ]);
      final secret = sha512.convert(seed).bytes.sublist(0, 32);
      secret[0] &= 0xF8;
      secret[31] = (secret[31] & 0x7F) | 0x40;
      final usual = ed.newKeyFromSeed(seed);
      expect(publicKeyFor(secret), ed.public(usual).bytes);
    }
  });

  void check(NodeKeys keys, List<int> start) {
    expect(keys.publicKey.sublist(0, start.length), start);
    expect(keys.publicKey, hasLength(32));
    expect(keys.privateKey, hasLength(64));
    // The form the firmware wants of the secret number.
    expect(keys.privateKey[0] & 7, 0);
    expect(keys.privateKey[31] & 0xC0, 0x40);
    expect(publicKeyFor(keys.privateKey), keys.publicKey);
    final message = utf8.encode('hello');
    expect(
      ed.verify(
        ed.PublicKey(keys.publicKey),
        Uint8List.fromList(message),
        sign(keys, message),
      ),
      isTrue,
    );
  }

  test('a found key starts with the wanted bytes and signs', () {
    for (final start in [
      [0x42],
      [0xB3],
      [0x0C, 0xF1],
    ]) {
      final walk = KeyWalk(Uint8List.fromList(start));
      NodeKeys? found;
      while (found == null) {
        found = walk.step();
      }
      check(found, start);
    }
  });

  test('about one key in 256 fits one byte, so none is passed over', () {
    final walk = KeyWalk(Uint8List.fromList([0x77]), random: math.Random(3));
    var hits = 0;
    const rounds = 60;
    for (var i = 0; i < rounds; i++) {
      if (walk.step() != null) hits++;
    }
    // Each round looks at 257 keys, and 1 - 1/e of them hold one.
    expect(walk.tries, rounds * 257);
    expect(hits, inInclusiveRange(rounds * 0.4, rounds * 0.85));
  });

  test('two searches never give the same key', () {
    NodeKeys one() {
      final walk = KeyWalk(Uint8List.fromList([0x55]));
      while (true) {
        if (walk.step() case final keys?) return keys;
      }
    }

    final (a, b) = (one(), one());
    expect(a.privateKey, isNot(b.privateKey));
    expect(a.privateKey.sublist(32), isNot(b.privateKey.sublist(32)));
  });

  test('the background search finds one, and can be stopped', () async {
    final search = IsolateKeySearch(Uint8List.fromList([0x21, 0x43]));
    final last = await search.events.last;
    expect(last, isA<KeyFound>());
    check((last as KeyFound).keys, [0x21, 0x43]);
    expect(last.tries, greaterThan(0));

    final long = IsolateKeySearch(Uint8List.fromList([1, 2, 3]));
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 50),
        long.cancel,
      ),
    );
    expect(await long.events.toList(), everyElement(isA<KeysTried>()));
    long.cancel(); // Twice is fine.
  });

  test('00 and FF are left to the firmware', () {
    expect(idStartAllowed(0), isFalse);
    expect(idStartAllowed(0xFF), isFalse);
    expect(idStartAllowed(1), isTrue);
    expect(idStartAllowed(0xFE), isTrue);
    expect(expectedTries(3), 16777216);
  });

  test('speed', () {
    final speed = measureKeySpeed(const Duration(milliseconds: 300));
    // ignore: avoid_print
    if (const bool.fromEnvironment('speed')) print('$speed keys a second');
    expect(speed, greaterThan(1000));
  });
}
