import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/direct_talks.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  late MeshDatabase db;
  late ProviderContainer container;

  setUp(() async {
    db = MeshDatabase.inMemory();
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    for (final key in ['r1', 'r2']) {
      await db
          .into(db.radios)
          .insert(
            RadiosCompanion.insert(
              publicKey: key,
              name: key,
              lastConnectedAt: 0,
            ),
          );
    }
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> say(
    String thread, {
    bool mine = false,
    MessageStatus? status,
    DateTime? sent,
    DateTime? stored,
    int textType = 0,
    String radio = 'r1',
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          radioKey: radio,
          kind: MessageKind.direct,
          thread: thread,
          outgoing: mine,
          body: 'hi',
          sentAt: (sent ?? DateTime(2027)).millisecondsSinceEpoch ~/ 1000,
          storedAt: (stored ?? DateTime(2027)).millisecondsSinceEpoch,
          status: status ?? MessageStatus.received,
          textType: Value(textType),
        ),
      );

  Future<Map<String, DirectTalk>> talks() async {
    final sub = container.listen(directTalksProvider('r1'), (_, _) {});
    addTearDown(sub.close);
    return container.read(directTalksProvider('r1').future);
  }

  test('who can be reached, and whose last message failed', () async {
    await say('d:wrote', mine: true, status: MessageStatus.failed);
    await say('d:wrote');
    await say('d:got', mine: true, status: MessageStatus.delivered);
    await say('d:got', mine: true, status: MessageStatus.failed);
    await say('d:silent', mine: true, status: MessageStatus.sent);
    // None of these is a chat with someone.
    await say('c:0');
    await say('d:server', textType: 1);
    await say('d:other', radio: 'r2');

    final found = await talks();
    expect(found.keys, unorderedEquals(['d:wrote', 'd:got', 'd:silent']));
    expect(found['d:wrote']!.reach, ContactReachability.twoWay);
    expect(found['d:wrote']!.lastFailed, isFalse, reason: 'they wrote since');
    expect(found['d:got']!.reach, ContactReachability.theyHeardYou);
    expect(found['d:got']!.lastFailed, isTrue);
    expect(found['d:got']!.wrote, isNull);
    expect(found['d:silent']!.reach, ContactReachability.noAnswerYet);
    expect(found['d:silent']!.lastFailed, isFalse);
  });

  test('when they last wrote is never later than it was', () async {
    final sent = DateTime(2027, 1, 1, 8);
    final stored = DateTime(2027, 1, 1, 12);
    // The radio kept it while the phone was away.
    await say('d:away', sent: sent, stored: stored);
    // Their clock runs ahead.
    await say('d:ahead', sent: DateTime(2031), stored: stored);
    final found = await talks();
    expect(found['d:away']!.wrote, sent);
    expect(found['d:ahead']!.wrote, stored);
  });

  test('last heard takes the later of an advert and a message', () {
    final now = DateTime(2027, 1, 10);
    DirectTalk wrote(DateTime at) =>
        (wrote: at, reach: ContactReachability.twoWay, lastFailed: false);
    final early = DateTime(2027, 1, 2), late = DateTime(2027, 1, 5);
    expect(laterHeard(early, wrote(late), now), late);
    expect(laterHeard(late, wrote(early), now), late);
    expect(laterHeard(null, wrote(early), now), early);
    expect(laterHeard(early, null, now), early);
    expect(laterHeard(null, wrote(DateTime(1970)), now), isNull);
  });

  test('nothing under the cover', () async {
    await say('d:wrote');
    container.read(coverModeProvider.notifier).raise();
    expect(await talks(), isEmpty);
  });
}
