import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/repeater_logins.dart';
import 'package:notoryx_core/app/repeater_settings_form.dart';

import '../support/fake_fleet_radio.dart';
import '../support/memory_login_vault.dart';

void main() {
  final ridge = 'ab' * 32;
  final creek = 'cd' * 32;
  late MemoryFleetSecrets fleet;
  late ProviderContainer container;

  setUp(() {
    fleet = MemoryFleetSecrets();
    container = ProviderContainer(
      overrides: [
        loginVaultProvider.overrideWithValue(MemoryLoginVault()),
        fleetSecretsProvider.overrideWithValue(fleet),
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

  test('nothing is saved where nothing was', () async {
    await container.read(onAdminPasswordChangedProvider)(ridge, 'new');
    final logins = container.read(savedLoginsProvider.notifier);
    expect(await logins.passwordFor(ridge), isNull);
    expect(fleet.saved, isEmpty);
  });
}
