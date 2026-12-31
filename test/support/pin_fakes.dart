import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:notoryx_core/app/app_pin.dart';

/// Keeps PIN records in memory, as secure storage would on a phone. Give the
/// same one to a second container to stand for the app starting again.
class MemoryPinVault implements PinVault {
  final values = <String, String>{};

  @override
  Future<String?> read(String name) async => values[name];

  @override
  Future<void> write(String name, String value) async => values[name] = value;

  @override
  Future<void> delete(String name) async => values.remove(name);
}

/// How many PINs were worked out, for checking that every try costs the same.
class DeriveCount {
  int calls = 0;
}

/// PIN storage and hashing that run at once in a test: a memory vault, few
/// rounds, no second isolate, and salts that repeat from run to run.
List<Override> pinTestOverrides(MemoryPinVault vault, {DeriveCount? count}) => [
  pinVaultProvider.overrideWithValue(vault),
  pinRoundsProvider.overrideWithValue(8),
  pinRandomProvider.overrideWithValue(Random(7)),
  pinDeriverProvider.overrideWithValue((
    String pin,
    Uint8List salt,
    int rounds,
  ) async {
    count?.calls++;
    return derivePin(pin, salt, rounds);
  }),
];
