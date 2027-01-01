/// Noticing that the saved chats can't be opened.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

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
