import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_pin.dart';
import 'package:notoryx_core/app/coverage_targets.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/repeater_logins.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/data/secure_storage.dart';
import 'package:notoryx_core/screens/sarneg/sarneg_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final kept = <String, String>{};

  setUp(() {
    calls.clear();
    kept.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final args = (call.arguments as Map).cast<String, Object?>();
      final key = args['key'] as String?;
      switch (call.method) {
        case 'read':
          return kept[key];
        case 'readAll':
          return kept;
        case 'write':
          kept[key!] = args['value']! as String;
        case 'delete':
          kept.remove(key);
        case 'deleteAll':
          kept.clear();
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  test('a read that fails never deletes what is stored', () async {
    await const SecureDbKeyStore().read();
    await const SecurePinVault().read(appPinName);
    await const SecureCoverageVault().read(coverageSeedName);
    await const SecureFleetSecrets().read('aa');
    await const SecureLoginVault().readAll('x');
    await const SecureSarnegStorage().read();
    expect(calls, hasLength(6));
    for (final call in calls) {
      final options = (call.arguments as Map)['options'] as Map;
      expect(options['resetOnError'], 'false', reason: '${call.arguments}');
    }
  });

  test('until the PIN is known, only what opens the app is given', () async {
    kept.addAll({appPinName: 'pin', 'notoryx_db_key': 'key'});
    secretsHeldBack = true;
    addTearDown(() => secretsHeldBack = false);
    expect(await const SecurePinVault().read(appPinName), 'pin');
    expect(await const SecureDbKeyStore().read(), 'key');
    for (final closed in [
      () => const SecureLoginVault().readAll('x'),
      () => const SecureSarnegStorage().read(),
      () => const SecureCoverageVault().read(coverageSeedName),
      () => const SecureCoverageVault().write(coverageSeedName, 'x'),
      () => const SecureCoverageVault().delete(coverageSeedName),
    ]) {
      await expectLater(closed(), throwsA(isA<SecretHeldBack>()));
    }
    secretsHeldBack = false;
    expect(await const SecureLoginVault().readAll('notoryx_db'), hasLength(1));
  });

  test('a reset forgets everything and leaves it working', () async {
    kept.addAll({appPinName: 'pin', 'notoryx_db_key': 'key'});
    await secureStorage.reset();
    expect(kept, isEmpty);
    expect(await secureStorage.works(), isTrue);

    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await expectLater(secureStorage.reset(), throwsStateError);
  });

  test('nothing opens secure storage in a way of its own', () {
    final own = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.readAsStringSync().contains('FlutterSecureStorage('))
          f.path,
    ];
    expect(own, ['lib/data/secure_storage.dart']);
  });

  test('a key is put aside once, and never written over', () async {
    const keys = SecureDbKeyStore();
    await keys.write('old');
    await keys.putAside('1');
    expect(await keys.read(), isNull);
    expect(kept.values, ['old']);
    await keys.write('newer');
    await keys.putAside('1');
    expect(await keys.read(), isNull);
    expect(kept.values, ['old']);
  });
}
