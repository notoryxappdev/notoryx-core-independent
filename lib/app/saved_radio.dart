/// The radio the app goes back to by itself: read from what the connection
/// saves, and forgotten on request.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'cover_mode.dart';
import 'radio_connector.dart';

/// The last radio connected, and how it was reached.
final class SavedRadio {
  const SavedRadio({
    required this.target,
    required this.radioKey,
    required this.radioName,
    required this.autoConnect,
  });

  final RadioTarget target;
  final String radioKey;
  final String radioName;

  /// Whether the app connects to it by itself when it starts.
  final bool autoConnect;

  static SavedRadio? decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final target = RadioTarget.fromJson(
        (json['target']! as Map).cast<String, Object?>(),
      );
      if (target == null) return null;
      return SavedRadio(
        target: target,
        radioKey: json['radioKey']! as String,
        radioName: json['radioName']! as String,
        autoConnect: json['autoConnect'] == true,
      );
    } on Object {
      return null; // unreadable counts as none
    }
  }
}

/// The saved radio as it changes, or null for none. None under the cover
/// either: its name and address would give the person away.
final savedRadioProvider = StreamProvider<SavedRadio?>(
  (ref) => uncovered(
    ref,
    null,
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(ConnectionController.lastRadioSetting)
        .map((m) => m[''])
        .distinct()
        .map(SavedRadio.decode),
  ),
);

/// Lets go of the radio and no longer connects to it by itself. Its chats
/// stay on this phone, and nothing changes on the radio.
Future<void> forgetRadio(WidgetRef ref) async {
  final store = ref.read(storeProvider);
  // First, so that nothing saves it again after it is gone.
  await ref.read(connectionProvider.notifier).disconnect();
  await store.removeSetting(ConnectionController.lastRadioSetting);
}
