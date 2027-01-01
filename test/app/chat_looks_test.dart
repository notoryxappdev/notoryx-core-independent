// The small rules behind how chats look.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/add_each_other.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/app/message_runs.dart';
import 'package:notoryx_core/app/node_look.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart'
    show failedBubble;
import 'package:notoryx_core/theme/core_palette.dart';

import '../support/radio_frames.dart';

void main() {
  late MeshDatabase db;
  late MeshStore store;

  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
  });
  tearDown(() => db.close());

  test('a run is the same sender, a short while apart', () async {
    final self = decodeFrame(selfInfoFrame()) as SelfInfo;
    await store.rememberRadio(self);
    Future<Message> post(String text, int at) async => (await store
        .saveIncoming(self.publicKey.hex, channelPost(text, at, slot: 1)))!;
    final first = await post('Ridge: one', 1700000000);
    final soon = await post('Ridge: two', 1700000060);
    final other = await post('Camp: three', 1700000070);
    final late = await post('Ridge: four', 1700000060 + 601);
    expect(sameRun(first, soon), isTrue);
    expect(sameRun(soon, other), isFalse);
    expect(sameRun(soon, late), isFalse);
    expect(
      sameRun(first.copyWith(outgoing: true), soon),
      isFalse,
      reason: 'yours and theirs',
    );
    expect(
      sameRun(first, soon.copyWith(signer: const Value('ab'))),
      isFalse,
      reason: 'anyone can use a name, so a signature starts a new run',
    );
  });

  test('the first emoji in a name, and nothing that is a letter', () {
    expect(emojiInName('Sam 🦊 north'), '🦊');
    expect(emojiInName('⛰️ Ridge'), '⛰️');
    expect(emojiInName('🇳🇱 Camp'), '🇳🇱');
    expect(emojiInName('👩‍🚒 Kim'), '👩‍🚒');
    for (final plain in ['', 'Sam', 'Zoë 2', '小林', '#trail', '© Ridge', 'A™']) {
      expect(emojiInName(plain), isNull, reason: plain);
    }
  });

  test('the note about adding each other is ended once, and capped', () async {
    Future<List<String>> done() async => [
      ...RegExp(r'"(\w+)"')
          .allMatches(await store.setting('add_each_other:aa') ?? '')
          .map((m) => m[1]!),
    ];
    for (var i = 0; i < addEachOtherKept + 2; i++) {
      await endAddEachOther(store, 'aa', 'p$i');
    }
    await endAddEachOther(store, 'aa', 'p5');
    expect(await done(), hasLength(addEachOtherKept));
    expect((await done()).first, 'p2');
    expect(await store.setting('add_each_other:bb'), isNull);
    await store.saveSetting('add_each_other:aa', 'not a list');
    await endAddEachOther(store, 'aa', 'p1');
    expect(await done(), ['p1']);
  });

  test('a message that failed reads well in every theme', () {
    for (final choice in AppThemeChoice.values) {
      for (final brightness in Brightness.values) {
        final theme = themeFor(choice, brightness);
        final p = theme.extension<CorePalette>()!;
        final box = failedBubble(p);
        final reason = '${choice.name} ${brightness.name}';
        expect(
          contrastBetween(p.ink, box),
          greaterThanOrEqualTo(4.5),
          reason: reason,
        );
        expect(
          contrastBetween(theme.colorScheme.error, box),
          greaterThanOrEqualTo(3),
          reason: 'the sign, $reason',
        );
        expect(box, isNot(p.mine), reason: reason);
      }
    }
  });
}
