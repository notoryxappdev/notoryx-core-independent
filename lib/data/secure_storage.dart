/// The device's secure storage, as everything in the app uses it.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'secrets_file.dart';

/// The one way into the device's secure storage.
///
/// A read that fails is an error here, never "nothing saved", and it deletes
/// nothing: a device that can't read its keys for a moment would otherwise
/// lose the key to the saved chats. Left to itself the package does delete:
///
/// * On Android it removes what it could not read, or everything, unless
///   `resetOnError` is off. Only this option differs from the package's own,
///   so what earlier versions saved is found and read as before. The package
///   goes by the options of whoever uses it first, which is why there is
///   only this one way.
/// * On Windows it deletes the file with everything in it, and no option
///   stops that. There [SecretsFile] stands guard over the file.
const secureStorage = AppSecureStorage();

const _plugin = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
);

/// Null where the package keeps no file that needs guarding.
final SecretsFile? _file = Platform.isWindows
    ? SecretsFile(_plugin, getApplicationSupportDirectory)
    : null;

/// While this is true, [secureStorage] gives out only what opens the app: the
/// PINs and the key to the chats. Set after the person started over, until it
/// is known whether a PIN guards what is saved here.
bool secretsHeldBack = false;

/// Something saved isn't given out now: see [secretsHeldBack].
final class SecretHeldBack implements Exception {
  const SecretHeldBack();

  @override
  String toString() => 'The app PIN can’t be read, so this stays closed.';
}

final class AppSecureStorage {
  const AppSecureStorage();

  static const _opensTheApp = [
    'notoryx_db_key',
    'notoryx_app_pin',
    'notoryx_duress_pin',
    'notoryx_pin_tries',
  ];

  static void _check([String? key]) {
    if (secretsHeldBack && !(key != null && _opensTheApp.any(key.startsWith))) {
      throw const SecretHeldBack();
    }
  }

  Future<String?> read({required String key}) async {
    _check(key);
    return switch (_file) {
      final file? => file.read(key),
      null => _plugin.read(key: key),
    };
  }

  Future<Map<String, String>> readAll() async {
    _check();
    return switch (_file) {
      final file? => file.readAll(),
      null => _plugin.readAll(),
    };
  }

  Future<void> write({required String key, required String value}) async {
    _check(key);
    await switch (_file) {
      final file? => file.write(key, value),
      null => _plugin.write(key: key, value: value),
    };
  }

  Future<void> delete({required String key}) async {
    _check(key);
    await switch (_file) {
      final file? => file.delete(key),
      null => _plugin.delete(key: key),
    };
  }

  /// Forgets everything, for good, so that storage that no longer answers
  /// can be used again. Throws when it still doesn't work afterwards.
  Future<void> reset() async {
    try {
      await switch (_file) {
        final file? => file.deleteAll(),
        null => _plugin.deleteAll(),
      };
    } on PlatformException {
      // On Android the package can't even begin while its key is broken.
      // The system's own copy of that key has to go as well.
      if (!Platform.isAndroid) rethrow;
      await const MethodChannel('notoryx/secure_storage')
          .invokeMethod<void>('reset');
    }
    if (!await works()) {
      throw StateError('Secure storage still doesn’t keep anything.');
    }
  }

  /// Whether something saved now can be read again.
  Future<bool> works() async {
    // Begins like a name that is never held back.
    const probe = 'notoryx_pin_tries_probe';
    try {
      await write(key: probe, value: 'x');
      final kept = await read(key: probe) == 'x';
      await delete(key: probe);
      return kept;
    } on Object {
      return false;
    }
  }
}
