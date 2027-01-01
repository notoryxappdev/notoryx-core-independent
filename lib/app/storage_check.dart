/// Noticing that the saved chats can't be opened.
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../data/secure_storage.dart';
import 'app_pin.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'db_encryption_control.dart';
import 'demo_mode.dart';

/// Set when the database is encrypted and the phone's secure storage doesn't
/// give its key. Then nothing that is saved can be read, and the app can't
/// work.
final storageProblemProvider = FutureProvider<DbKeyUnavailable?>((ref) async {
  try {
    await ref.watch(databaseProvider).customSelect('SELECT 1').get();
  } on DbKeyUnavailable catch (e) {
    return e;
  } on Object {
    // Anything else shows where it matters.
  }
  return null;
}, retry: (_, _) => null);

/// Done when the database was spoiled while it was being encrypted or
/// decrypted, and was closed. Starting the app over opens it from the copy
/// made before.
final databaseGivenUpProvider = FutureProvider<bool>((ref) async {
  await ref.watch(databaseProvider).givenUp;
  return true;
});

/// Sets the saved chats that can't be opened aside, so that the app can begin
/// empty. The file is kept. When their key comes after all, nothing is done
/// and the app opens them. Tests replace this.
final setChatsAsideProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    refuseInDemo(ref.read(demoModeProvider));
    final file = await meshDatabaseFile();
    if (await setAsideDatabase(file, ref.read(dbKeyStoreProvider)) != null) {
      databaseSetAside = true;
    }
  },
);

/// The way out when the lock has a PIN and that can't be read: sets the saved
/// chats aside, so that the app can begin empty. Gives whether the app has to
/// be started over now. Nothing is done when the PIN can be read
/// after all, or under the cover, which shows that it could be.
///
/// The database is closed first, as the files of one in use can't be moved
/// safely. If moving them then fails, the app starts over as it was: locked.
final leaveLockedChatsProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    refuseInDemo(ref.read(demoModeProvider));
    if (ref.read(coverModeProvider) ||
        await ref.read(appPinProvider.notifier).hasPinNow() != null) {
      return false;
    }
    final file = await meshDatabaseFile();
    final keys = ref.read(dbKeyStoreProvider);
    await ref.read(databaseProvider).close();
    try {
      if (await setAsideDatabase(file, keys, evenIfOpen: true) != null) {
        databaseSetAside = true;
      }
    } on FileSystemException {
      // The lock is there again, and with it this way out.
    }
    return true;
  },
);

/// Whether to offer [resetSecretsProvider]: chats were set aside, and secure
/// storage still doesn't work.
final offersResetProvider = Provider<bool>((ref) {
  if (!chatsAsideBefore) return false;
  final pins = ref.watch(appPinProvider);
  if (pins.hasError) return true;
  final encrypted = ref.watch(dbEncryptionDefaultProvider).value;
  return encrypted == EncryptionDefault.failed && !(pins.value?.hasPin ?? true);
});

/// Forgets everything in secure storage, for good, so that it can be used
/// again. Gives whether it did: nothing is done when it works after all.
///
/// The chats there are now stay. Their key is lost with the rest, so they
/// are decrypted before and get a new one afterwards.
final resetSecretsProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    refuseInDemo(ref.read(demoModeProvider));
    final hasPin = await ref.read(appPinProvider.notifier).hasPinNow();
    if (hasPin ?? false) return false;
    if (hasPin != null && await secureStorage.works()) return false;
    final db = ref.read(databaseProvider);
    final file = await meshDatabaseFile();
    final keys = ref.read(dbKeyStoreProvider);
    final encrypted = !isPlainDatabase(file);
    if (encrypted) await decryptDatabase(db, file, keys);
    await secureStorage.reset();
    if (encrypted) await encryptDatabase(db, file, keys);
    return true;
  },
);
