import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/repeater_logins.dart';
import 'package:notoryx_core/app/repeater_settings_form.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/saved_password_sync.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;

import '../support/fake_fleet_radio.dart';
import '../support/memory_login_vault.dart';

void main() {
  final ridge = 'ab' * 32;
  final creek = 'cd' * 32;
  late MemoryFleetSecrets fleet;
  late ProviderContainer container;

  setUp(() {
    fleet = MemoryFleetSecrets();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    container = ProviderContainer(
      overrides: [
        loginVaultProvider.overrideWithValue(MemoryLoginVault()),
        fleetSecretsProvider.overrideWithValue(fleet),
        databaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(container.dispose);
  });

  test('a changed admin password replaces the saved ones', () async {
    final logins = container.read(savedLoginsProvider.notifier);
    await logins.save(ridge, 'old', DateTime(2026, 12, 1));
    await logins.save(creek, 'other', DateTime(2026, 12, 1));
    fleet.saved[ridge] = 'old';

    await container.read(onAdminPasswordChangedProvider)(ridge, 'new');
    expect(await logins.passwordFor(ridge), 'new');
    expect(fleet.saved[ridge], 'new');
    // Only that repeater's.
    expect(await logins.passwordFor(creek), 'other');
    expect(fleet.saved.containsKey(creek), isFalse);
  });

  test('a change is announced once, and not kept', () async {
    final heard = <PasswordChange>[];
    container.read(passwordChangesProvider).stream.listen(heard.add);
    await container.read(onAdminPasswordChangedProvider)(
      ridge.toUpperCase(),
      'new',
    );
    await pumpEventQueue();
    expect(heard, [(publicKey: ridge, password: 'new')]);
  });

  test('passwords of the fleet page are listed and forgotten too', () async {
    final logins = container.read(savedLoginsProvider.notifier);
    await logins.save(ridge, 'one', DateTime(2026, 12, 1));
    final list = container.read(fleetStoreProvider);
    await list.add(ridge, name: 'Ridge Relay');
    await list.add(creek, name: 'Creek Relay');
    await list.add('ef' * 32, name: 'No password');
    fleet.saved.addAll({ridge: 'one', creek: 'two'});
    container.listen(keptPasswordsProvider, (_, _) {});
    expect(await container.read(keptPasswordsProvider.future), [
      (
        publicKey: ridge,
        savedAt: DateTime(2026, 12, 1),
        fleetName: 'Ridge Relay',
      ),
      (publicKey: creek, savedAt: null, fleetName: 'Creek Relay'),
    ]);

    await container.read(passwordForgetterProvider).forget(ridge);
    expect(await logins.passwordFor(ridge), isNull);
    expect(fleet.saved.keys, [creek]);
    await container.read(passwordForgetterProvider).forgetAll();
    expect(fleet.saved, isEmpty);
    await pumpEventQueue();
    expect(await container.read(keptPasswordsProvider.future), isEmpty);
  });

  test('nothing is saved where nothing was', () async {
    await container.read(onAdminPasswordChangedProvider)(ridge, 'new');
    final logins = container.read(savedLoginsProvider.notifier);
    expect(await logins.passwordFor(ridge), isNull);
    expect(fleet.saved, isEmpty);
  });
}
