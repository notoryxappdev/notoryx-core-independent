// Starting over from the lock, and resetting secure storage, with real files.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/app_pin.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/db_encryption_control.dart';
import 'package:notoryx_core/app/storage_check.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/pin_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory dir;
  late File file;
  late FlakyPinVault pins;
  late ProviderContainer app;
  final kept = <String, String>{};

  Future<void> launch() async {
    final key = await prepareDatabase(file, const SecureDbKeyStore());
    app = ProviderContainer(
      overrides: [
        ...pinTestOverrides(pins),
        databaseProvider.overrideWith((ref) {
          final db = MeshDatabase(
            NativeDatabase(
              file,
              setup: key == null
                  ? null
                  : (raw) => raw.execute("PRAGMA key = '$key'"),
            ),
          );
          ref.onDispose(db.close);
          return db;
        }),
      ],
    );
  }

  Future<String?> marker() => app.read(storeProvider).setting('marker');
  List<File> aside() => [
    for (final f in dir.listSync().whereType<File>())
      if (f.path.contains('.set-aside-')) f,
  ];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nx_over');
    file = File('${dir.path}/notoryx.sqlite');
    pins = FlakyPinVault();
    kept.clear();
    messenger
      ..setMockMethodCallHandler(paths, (_) async => dir.path)
      ..setMockMethodCallHandler(storage, (call) async {
        final args = call.arguments as Map;
        final key = args['key'] as String?;
        switch (call.method) {
          case 'read':
            return kept[key];
          case 'write':
            kept[key!] = args['value'] as String;
          case 'delete':
            kept.remove(key);
          case 'deleteAll':
            kept.clear();
        }
        return null;
      });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(paths, null)
        ..setMockMethodCallHandler(storage, null);
    });
    await launch();
    await app.read(storeProvider).saveSetting('marker', 'old');
  });

  tearDown(() async {
    databaseSetAside = false;
    app.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await dir.delete(recursive: true);
  });

  test('leaves the locked chats only when the PIN can’t be read', () async {
    final leave = app.read(leaveLockedChatsProvider);
    expect(await leave(), isFalse);
    pins.broken = true;
    app.read(coverModeProvider.notifier).raise();
    expect(await leave(), isFalse);
    app.read(coverModeProvider.notifier).drop();
    expect(await marker(), 'old');
    expect(aside(), isEmpty);

    expect(await leave(), isTrue);
    expect(aside(), hasLength(1));
    app.dispose();
    await launch();
    expect(await marker(), isNull);
  });

  for (final (end, locks) in [
    ('.unreadable-1', false),
    ('.set-aside-1', true),
  ]) {
    test('a PIN from before ${locks ? 'locks' : 'doesn’t lock'} the app with '
        'a file $end', () async {
      await app.read(appPinProvider.notifier).setPin('2580');
      app.dispose();
      await file.rename('${file.path}$end');
      addTearDown(() => startedOverBefore = chatsAsideBefore = false);
      app = ProviderContainer(
        overrides: [
          ...pinTestOverrides(pins),
          databaseProvider.overrideWith((ref) {
            final db = MeshDatabase.open();
            ref.onDispose(db.close);
            return db;
          }),
        ],
      );
      app.read(appLockProvider);
      for (var i = 0; i < 100 && !app.read(appLockProvider).locked; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await marker(), isNull);
      expect(chatsAsideBefore, isTrue);
      expect(app.read(appLockProvider).locked, locks);
    });
  }

  test('so does it with chats that are encrypted and have their key', () async {
    await app.read(dbEncryptionProvider.notifier).set(true);
    final old = kept['notoryx_db_key'];
    pins.broken = true;
    expect(await app.read(leaveLockedChatsProvider)(), isTrue);
    app.dispose();
    await launch();
    expect(await marker(), isNull);
    expect(kept.values, [old], reason: 'put aside with its file');
    expect(kept, isNot(contains('notoryx_db_key')));

    // Encrypted once, encrypted again, also where that isn't the default, and
    // also once the app was closed since.
    databaseSetAside = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(
      await app.read(dbEncryptionDefaultProvider.future),
      EncryptionDefault.encrypted,
    );
    expect(isPlainDatabase(file), isFalse);
  });

  test('a reset keeps the chats there are now, under a new key', () async {
    await app.read(dbEncryptionProvider.notifier).set(true);
    final old = kept['notoryx_db_key'];
    kept['a password'] = 'x';
    final reset = app.read(resetSecretsProvider);
    expect(await reset(), isFalse, reason: 'it works');
    expect(kept, contains('a password'));

    pins.broken = true;
    expect(await reset(), isTrue);
    expect(kept.keys, ['notoryx_db_key']);
    expect(kept.values, isNot([old]));
    app.dispose();
    await launch();
    expect(await marker(), 'old');
    expect(isPlainDatabase(file), isFalse);
  });
}
