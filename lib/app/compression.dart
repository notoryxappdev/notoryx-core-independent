/// Which chats send their messages SMAZ-compressed.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

const _prefix = 'smaz.';

/// The chats of a radio, by its key, with compression on.
final compressedThreadsProvider = StreamProvider.family<Set<String>, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_prefix)
      .map(
        (rows) => {
          for (final e in rows.entries)
            if (e.value == 'on')
              if (e.key.startsWith('d:'))
                e.key
              else if (e.key.startsWith('$radioKey.'))
                e.key.substring(radioKey.length + 1),
        },
      ),
);

/// Turns compression on or off for [thread] of the radio [radioKey].
Future<void> setCompressed(
  MeshStore store,
  String radioKey,
  String thread,
  bool on,
) => on
    ? store.saveSetting(smazSetting(radioKey, thread), 'on')
    : store.removeSetting(smazSetting(radioKey, thread));
