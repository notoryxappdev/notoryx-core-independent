/// The emoji to react with besides the first six, and the ones used last.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';

enum EmojiGroup { faces, gestures, hearts, objects }

/// What each group offers. They go out as the six do, see `reactionText`, so
/// each has to be one that `parseReaction` reads.
const emojiChoices = {
  EmojiGroup.faces: [
    '😀', '😃', '😄', '😁', '😆', '😅', '🤣', '😂', '🙂', '😉', '😊', //
    '😇', '😍', '🤩', '😘', '😋', '😜', '🤪', '🤗', '🤭', '🤫', '🤔',
    '🤨', '😐', '😶', '😏', '🙄', '😬', '😌', '😴', '🤒', '🤕', '🤢',
    '🥵', '🥶', '😵', '🤯', '🥳', '😎', '🤓', '😕', '😟', '😮', '😲',
    '😳', '🥺', '😨', '😰', '😢', '😭', '😱', '😞', '😩', '🥱', '😤',
    '😡', '🤬', '💀', '🤡', '👻', '👽', '🤖',
  ],
  EmojiGroup.gestures: [
    '👍', '👎', '👌', '✌️', '🤞', '🤟', '🤘', '🤙', '👈', '👉', '👆', //
    '👇', '☝️', '✋', '🖐️', '👋', '✊', '👊', '👏', '🙌', '👐', '🤝',
    '🙏', '💪', '👀', '🙋', '🤷', '🤦', '🫡', '🚶', '🏃', '🧗',
  ],
  EmojiGroup.hearts: [
    '❤️', '🧡', '💛', '💚', '💙', '💜', '🖤', '🤍', '🤎', '💔', '💕', //
    '💖', '💯', '✨', '⭐', '🌟', '🔥', '🎉', '🎊',
  ],
  EmojiGroup.objects: [
    '✅', '❌', '❓', '❗', '⚠️', '🆗', '🚫', '📍', '🗺️', '🧭', '⛺', //
    '🏠', '🏔️', '🌲', '🌊', '☀️', '⛅', '🌧️', '⛈️', '❄️', '🌙', '🌈',
    '💧', '🐕', '🐻', '🦌', '🐦', '🐟', '🚗', '🚲', '🛶', '🚁', '🚑',
    '🚒', '📡', '📻', '📱', '🔋', '🔌', '🔦', '🔧', '🔑', '💡', '📷',
    '⏰', '⏳', '🔔', '🔇', '☕', '🍺', '🍕', '🍎', '🎂', '🎁', '🎣',
    '🏆', '🩹', '🧯',
  ],
};

const _usedSetting = 'emoji_used';

/// How many of the emoji used last are kept.
const emojiUsedKept = 16;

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

/// The emoji reacted with on this phone, the last one first.
final usedEmojiProvider = StreamProvider<List<String>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(_usedSetting)
        .map((s) => _decode(s[''])),
  ),
);

/// Puts [emoji] first among the ones used last.
Future<void> noteEmojiUsed(MeshStore store, String emoji) =>
    store.changeSetting(
      _usedSetting,
      (now) => jsonEncode(
        [
          emoji,
          ..._decode(now).where((e) => e != emoji),
        ].take(emojiUsedKept).toList(),
      ),
    );
