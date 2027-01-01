/// Noticing that the saved chats can't be opened.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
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
