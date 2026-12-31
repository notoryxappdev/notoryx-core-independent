/// Passwords are kept in two places: the ones saved when logging in, and
/// the ones the fleet page polls with. This keeps both right after a change
/// and lists and forgets them together.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fleet.dart';
import 'fleet_radio.dart';
import 'repeater_logins.dart';
import 'safety.dart';

/// Puts [password] in place of the one saved for the repeater [serverHex],
/// for logging in and for the fleet page. Where none was saved, none is
/// saved now: keeping a password is the person's choice.
Future<void> followAdminPassword(
  Ref ref,
  String serverHex,
  String password,
) async {
  // Pages that hold the old one to log in again with.
  ref.read(passwordChangesProvider).add((
    publicKey: serverHex.toLowerCase(),
    password: password,
  ));
  final logins = ref.read(savedLoginsProvider.notifier);
  if (await logins.passwordFor(serverHex) != null) {
    await logins.save(serverHex, password, ref.read(safetyClockProvider)());
  }
  final fleet = ref.read(fleetSecretsProvider);
  if ((await fleet.read(serverHex))?.isNotEmpty ?? false) {
    await fleet.write(serverHex, password);
    ref.invalidate(fleetHasPasswordProvider(serverHex));
  }
}

/// A repeater or room server with a password on this phone. [savedAt] is
/// null when only the fleet page has one; [fleetName] is the name it has
/// there, or null when the fleet page has no password for it.
typedef KeptPassword = ({
  String publicKey,
  DateTime? savedAt,
  String? fleetName,
});

/// Every password kept on this phone, from either place, one line for each
/// repeater. The passwords themselves are not in it.
final keptPasswordsProvider = FutureProvider.autoDispose<List<KeptPassword>>((
  ref,
) async {
  final logins = await ref.watch(savedLoginsProvider.future);
  final fleet = await ref.watch(fleetProvider.future);
  final has = await Future.wait([
    for (final r in fleet) ref.watch(fleetHasPasswordProvider(r.key).future),
  ]);
  final names = {
    for (final (i, r) in fleet.indexed)
      if (has[i]) r.key: r.label,
  };
  return [
    for (final l in logins)
      (
        publicKey: l.publicKey,
        savedAt: l.savedAt,
        fleetName: names.remove(l.publicKey),
      ),
    for (final MapEntry(:key, :value) in names.entries)
      (publicKey: key, savedAt: null, fleetName: value),
  ];
});

/// Forgets kept passwords in both places.
final passwordForgetterProvider = Provider<PasswordForgetter>(
  PasswordForgetter._,
);

/// See [passwordForgetterProvider].
final class PasswordForgetter {
  PasswordForgetter._(this._ref);

  final Ref _ref;

  Future<void> _forgetFleet(String publicKey) async {
    await _ref.read(fleetSecretsProvider).delete(publicKey);
    _ref.invalidate(fleetHasPasswordProvider(publicKey));
  }

  /// Forgets every password kept for [publicKey].
  Future<void> forget(String publicKey) async {
    await _forgetFleet(publicKey);
    await _ref.read(savedLoginsProvider.notifier).forget(publicKey);
  }

  /// Forgets every password there is.
  Future<void> forgetAll() async {
    for (final r in await _ref.read(fleetStoreProvider).watch().first) {
      await _forgetFleet(r.key);
    }
    await _ref.read(savedLoginsProvider.notifier).forgetAll();
  }
}
