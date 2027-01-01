/// Takes the passwords and keys out of console lines that earlier versions
/// stored, once, and again after a backup was restored. Nothing is sent and nothing is shown.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';

final secretCleanupProvider = FutureProvider<void>((ref) async {
  final store = ref.watch(storeProvider);
  final log = ref.read(connectionLogProvider);
  try {
    await store.maskStoredSecrets();
  } on Object {
    // What went wrong could quote a line, so it isn't repeated. It is tried
    // again the next time the app starts.
    log.add('console lines: not cleaned yet');
  }
});
