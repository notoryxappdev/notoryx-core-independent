import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/emoji_choices.dart';
import 'package:notoryx_core/app/reactions.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('every emoji offered is read back as a reaction', () {
    for (final group in emojiChoices.values) {
      expect(group.toSet(), hasLength(group.length), reason: 'none twice');
      for (final emoji in group) {
        final read = parseReaction(reactionText(emoji, 'On my way'));
        expect(read?.emoji, emoji);
        expect(read!.matches('On my way'), isTrue);
      }
    }
    expect(emojiChoices.values.expand((e) => e).length, greaterThan(150));
  });

  test('the ones used last come first, and not for ever', () async {
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    for (final e in ['👍', '🔥', '👍']) {
      await noteEmojiUsed(store, e);
    }
    expect(await store.setting('emoji_used'), '["👍","🔥"]');
    for (final e in emojiChoices[EmojiGroup.faces]!) {
      await noteEmojiUsed(store, e);
    }
    final kept = await store.setting('emoji_used');
    expect(kept, startsWith('["🤖","👽"'));
    expect(kept!.split(','), hasLength(emojiUsedKept));
    await db.close();
  });
}
