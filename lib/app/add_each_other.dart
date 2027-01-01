/// The note in a direct chat that both sides have to add each other. It goes
/// for good once the other person has written, or when it is closed.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';

String _setting(String radioKey) => 'add_each_other:$radioKey';

/// How many people are remembered for each radio.
const addEachOtherKept = 500;

List<String> _decode(String? raw) {
  if (raw == null) return const [];
  try {
    return switch (jsonDecode(raw)) {
      final List<Object?> all => all.whereType<String>().toList(),
      _ => const [],
    };
  } on FormatException {
    return const [];
  }
}

/// The public keys of those whose chat no longer needs the note.
final addEachOtherDoneProvider = StreamProvider.family<Set<String>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const {},
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(_setting(radioKey))
        .map((s) => s[''])
        .distinct()
        .map((raw) => _decode(raw).toSet()),
  ),
);

/// Leaves the note out of the chat with [publicKey] from now on.
Future<void> endAddEachOther(
  MeshStore store,
  String radioKey,
  String publicKey,
) => store.changeSetting(_setting(radioKey), (raw) {
  final done = _decode(raw);
  if (done.contains(publicKey)) return raw;
  final all = [...done, publicKey];
  return jsonEncode(
    all.length > addEachOtherKept
        ? all.sublist(all.length - addEachOtherKept)
        : all,
  );
});
