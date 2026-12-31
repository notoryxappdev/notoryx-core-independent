// The spam filter's other signs, how many copies stay, and channels that
// are left alone.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/internet_posts.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/spam_crowd.dart';
import 'package:notoryx_core/app/spam_filter.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

const _sale = 'Come and see the big antenna sale';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('one character many times is told from ordinary writing', () {
    expect(hasLongRun('!' * 20), isTrue);
    expect(hasLongRun('Hey ${'aA' * 10}'), isTrue);
    expect(hasLongRun('👨‍👩‍👧' * 20), isTrue);
    for (final fine in [
      '!' * 19,
      'Nooooooooo way',
      '1${'0' * 30}',
      'a${' ' * 30}b',
      '👍👎' * 15,
      'Check-in: ${'!' * 25}',
    ]) {
      expect(hasLongRun(fine), isFalse, reason: fine);
    }
  });

  group('the same sentence from several names', () {
    late CrowdFinder finder;
    setUp(() => finder = CrowdFinder(myName: 'Base'));
    bool from(
      String sender,
      String body, {
      int at = 0,
      String thread = 'c:1',
    }) => finder.isCrowdPost(
      thread: thread,
      sender: sender,
      body: body,
      storedAt: at * 60000,
      sentAt: at * 60,
    );

    test('counts from the third name, however it is dressed up', () {
      expect(from('Ann', _sale), isFalse);
      expect(from('Ann', _sale, at: 1), isFalse, reason: 'the same name');
      expect(from('Bob', '  COME and see the BIG antenna sale!!'), isFalse);
      expect(from('Cat', 'Come аnd see thе big antenna sale 🎉'), isTrue);
      expect(from('Ann', _sale, at: 2), isTrue);
    });

    test('is apart for each channel, and only within half an hour', () {
      expect(from('Ann', _sale), isFalse);
      expect(from('Bob', _sale, thread: 'c:2'), isFalse);
      expect(from('Cat', _sale, at: 10), isFalse);
      expect(from('Dan', _sale, at: 45), isFalse);
      expect(from('Eve', _sale, at: 60), isFalse, reason: 'Cat is long ago');
    });

    test('leaves greetings and what people send alike', () {
      for (final body in [
        'Good morning everyone',
        'SOS we need help at the old mill now',
        'Check-in: all is well here with me today',
        'Is everyone there? @[Base] do you hear this at all',
        '@[Ridge] yes I can hear you loud and clear',
        'Join us on meshcore://channel/add?name=x and say hello to us',
      ]) {
        for (final name in ['Ann', 'Bob', 'Cat', 'Dan']) {
          expect(from(name, body), isFalse, reason: body);
        }
      }
    });
  });

  group('in a chat', () {
    late MeshDatabase db;
    late MeshStore store;
    late MessageFilters filters;
    late String radio;
    var at = 1000;

    setUp(() async {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      filters = MessageFilters(store);
      final self = decodeFrame(selfInfoFrame(name: 'Me')) as SelfInfo;
      await store.rememberRadio(self);
      radio = self.publicKey.hex;
      List<int> channel(int slot, int secret) => [
        ...channelInfoFrame(slot, '#c$slot').take(34),
        ...List.filled(16, secret),
      ];
      await store.saveChannels(radio, [
        for (final slot in [0, 1])
          decodeFrame(channel(slot, slot + 5)) as ChannelInfo,
      ]);
    });
    tearDown(() => db.close());

    Future<Message> receive(String text, {int slot = 0}) async =>
        (await store.saveIncoming(
          radio,
          channelPost(text, ++at, slot: slot),
          judge: filters.judge,
        ))!;
    Future<String?> reason(Message m) async =>
        (await store.message(m.id))!.hiddenBy;
    Future<List<int>> secret(int slot) async =>
        (await store.channels(radio)).firstWhere((c) => c.slot == slot).secret;

    test('the number of copies counts for new posts and old ones', () async {
      await setSpamFilter(store, on: true);
      await filters.setCopies(1);
      await filters.reapply();
      final posts = [
        for (var i = 0; i < 4; i++) await receive('Ann: Net at 7'),
      ];
      expect(
        [for (final m in posts) m.hiddenBy],
        [null, 'repeat', 'repeat', 'repeat'],
      );
      await filters.setCopies(3);
      await filters.reapply();
      expect(
        [for (final m in posts) await reason(m)],
        [null, null, null, 'repeat'],
      );
      await filters.setCopies(spamCopiesShown);
      expect(await store.setting(filterMoreSetting), isNull);
    });

    test('several names and long runs hide only when turned on', () async {
      final posts = [
        for (final name in ['Ann', 'Bob', 'Cat'])
          await receive('$name: $_sale'),
        await receive('Dan: ${'!' * 30}'),
        await receive('Dan: SOS ${'A' * 30}'),
      ];
      expect([for (final m in posts) m.hiddenBy], everyElement(isNull));
      await filters.setCrowds(on: true);
      await filters.setRuns(on: true);
      await filters.reapply();
      expect(
        [for (final m in posts) await reason(m)],
        [null, null, 'crowd', 'run', null],
      );
      expect((await receive('Eve: $_sale')).hiddenBy, 'crowd');
      expect((await receive('Eve: ${'?' * 30}')).hiddenBy, 'run');
      expect(
        hiddenReason((await store.message(posts[2].id))!)?.kind,
        HiddenKind.crowd,
      );
    });

    test(
      'a channel left alone shows all but what was hidden by hand',
      () async {
        await filters.saveRule(FilterRule(id: 1, words: 'raffle'));
        final byRule = await receive('Ann: raffle here');
        final marked = await receive('Ann: cheap boots at my shop today');
        final elsewhere = await receive('Ann: raffle there', slot: 1);
        await filters.markSpam(marked);
        expect(await reason(byRule), 'rule:raffle');

        await filters.setFiltered(await secret(0), on: false);
        await filters.reapply();
        expect(await reason(byRule), isNull);
        expect(await reason(marked), 'marked');
        expect(await reason(elsewhere), 'rule:raffle');
        expect((await receive('Ann: raffle again')).hiddenBy, isNull);
        final tried = await (await filters.postsToTry()).tryOut(
          FilterRule(id: 2, words: 'raffle'),
        );
        expect(tried.hidden, 1, reason: 'only the one in the other channel');

        await filters.setFiltered(await secret(0), on: true);
        await filters.reapply();
        expect(await reason(byRule), 'rule:raffle');
      },
    );

    test('posts from the internet follow the same choices', () {
      InternetPost post(String sender, String body, int at) => InternetPost(
        channel: 'one',
        sender: sender,
        body: body,
        sentAt: at,
        gotAt: at,
      );
      final posts = [
        for (final (i, name) in ['Ann', 'Bob', 'Cat'].indexed)
          post(name, _sale, 100 + i),
        post('Dan', '!' * 30, 110),
      ];
      List<String> left(FilterSetup setup) => [
        for (final p in internetPostsPassing(posts, setup)) p.sender,
      ];
      expect(left(FilterSetup(crowds: true, runs: true)), ['Ann', 'Bob']);
      expect(
        left(FilterSetup(crowds: true, runs: true, unfiltered: {'one'})),
        hasLength(4),
      );
    });
  });
}
