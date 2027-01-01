import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:notoryx_core/app/app_lock.dart';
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

/// Secure storage that can't be read while [broken], as happens on a phone
/// now and then.
class FlakyPinVault extends MemoryPinVault {
  bool broken = false;

  /// What can't be read while the rest can.
  Set<String> brokenNames = {};

  @override
  Future<String?> read(String name) async {
    if (broken || brokenNames.contains(name)) {
      throw StateError('secure storage is not answering');
    }
    return super.read(name);
  }
}

/// How many PINs were worked out, for checking that every try costs the same.
class DeriveCount {
  int calls = 0;
}

/// PIN storage and hashing that run at once in a test: a memory vault, few
/// rounds, no second isolate, and salts that repeat from run to run. The
/// app's running time follows the test's clock, unless [uptime] is given to
/// let the two drift apart. [working] holds each try up, as the many rounds
/// do on a phone.
List<Override> pinTestOverrides(
  PinVault vault, {
  DeriveCount? count,
  Duration Function()? uptime,
  Future<void> Function()? working,
}) => [
  pinUptimeProvider.overrideWith((ref) {
    if (uptime != null) return uptime;
    final clock = ref.read(appLockClockProvider);
    final started = clock();
    return () => clock().difference(started);
  }),
  pinVaultProvider.overrideWithValue(vault),
  pinRoundsProvider.overrideWithValue(8),
  pinRandomProvider.overrideWithValue(Random(7)),
  pinDeriverProvider.overrideWithValue((
    String pin,
    Uint8List salt,
    int rounds,
  ) async {
    count?.calls++;
    await working?.call();
    return derivePin(pin, salt, rounds);
  }),
];
