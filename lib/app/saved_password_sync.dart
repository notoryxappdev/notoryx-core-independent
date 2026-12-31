/// Keeps saved admin passwords right after one is changed on a repeater.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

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
