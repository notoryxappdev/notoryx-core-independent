import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/shared_items.dart';
import 'package:notoryx_core/app/spam_filter.dart';
import 'package:notoryx_core/app/text_folding.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/mesh_photo.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

FilterRule _rule(
  String words, {
  int id = 1,
  RuleField field = RuleField.text,
  RuleMatch match = RuleMatch.contains,
  bool on = true,
}) => FilterRule(id: id, words: words, field: field, match: match, on: on);

/// A store whose list of radios can't be read the first time.
class _FailsOnce extends MeshStore {
  _FailsOnce(super.db);

  bool failed = false;

  @override
  Stream<List<Radio>> watchRadios() {
    if (failed) return super.watchRadios();
    failed = true;
    return Stream.error(StateError('busy'));
  }
}

/// A store where something happens right after stored posts were read.
class _Interrupted extends MeshStore {
  _Interrupted(super.db);

  Future<void> Function()? then;

  @override
  Future<List<Message>> channelPosts({
    required String radioKey,
    String? thread,
    DateTime? since,
    int? after,
    int? limit,
  }) async {
    final posts = await super.channelPosts(
      radioKey: radioKey,
      thread: thread,
      since: since,
      after: after,
      limit: limit,
    );
    final next = then;
    then = null;
    await next?.call();
    return posts;
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('a rule', () {
    test('finds words anywhere, as a whole word, or as the whole post', () {
      expect(_rule('sale').matches(text: 'Big SALES day'), isTrue);
      final word = _rule('sale', match: RuleMatch.word);
      expect(word.matches(text: 'Big SALES day'), isFalse);
      expect(word.matches(text: 'Sale!'), isTrue);
      final exact = _rule('ping', match: RuleMatch.exact);
      expect(exact.matches(text: ' Ping '), isTrue);
      expect(exact.matches(text: 'ping pong'), isFalse);
    });

    test('looks at the text, the sender, or either', () {
      expect(_rule('bob').matches(text: 'hi', sender: 'Bob'), isFalse);
      expect(
        _rule('bob', field: RuleField.sender).matches(text: 'x', sender: 'Bob'),
        isTrue,
      );
      expect(
        _rule('bob', field: RuleField.sender).matches(text: 'bob', sender: 'A'),
        isFalse,
      );
      final either = _rule('bob', field: RuleField.either);
      expect(either.matches(text: 'bob?'), isTrue);
      expect(either.matches(text: 'x', sender: 'bob'), isTrue);
    });

    test('isn’t fooled by borrowed letters, and symbols are only symbols', () {
      expect(_rule('crypto').matches(text: 'Ϲrурto'), isTrue);
      expect(_rule('c++').matches(text: 'learn C++ now'), isTrue);
      expect(_rule('a.c').matches(text: 'abc'), isFalse);
      expect(_rule('   ').matches(text: 'anything'), isFalse);
      // An emoji alone still works.
      expect(_rule('🚀').matches(text: 'to the moon 🚀'), isTrue);
    });

    test('a whole word ends where the word does, in any script', () {
      bool finds(String words, String text) =>
          _rule(words, match: RuleMatch.word).matches(text: text);
      expect(finds('cheap antennas', 'Cheap antennas, today!'), isTrue);
      expect(finds('c++', 'C++, anyone?'), isTrue);
      expect(finds('عرض', 'اليوم عرض خاص'), isTrue);
      expect(finds('عرض', 'اليوم معرض خاص'), isFalse);
      // A vowel sign belongs to the letter before it.
      expect(finds('कर', 'करो'), isFalse);
      expect(finds('कर', 'कर दो'), isTrue);
      // An emoji is never part of a word.
      expect(finds('🚀', 'to the moon🚀🚀'), isTrue);
      expect(finds('sale', '🔥sale🔥'), isTrue);
    });

    test('finds any words again, however odd', () {
      for (final words in [
        r'\d+ (.*) [a-z] ^$ {2} | ? */-',
        'https://example.com/?a=1&b=%20',
        'a' * 5000,
        '👩‍👩‍👧‍👦 ❤️ 🇬🇧 1️⃣',
        'שלום עולם',
        'مرحبا\u200Fبالعالم',
        '山の天気',
        'e\u0301',
        '“”\'"',
        '\uD83D', // half an emoji
        '.',
      ]) {
        final around = 'before $words after';
        expect(_rule(words).matches(text: around), isTrue, reason: words);
        expect(
          _rule(words, match: RuleMatch.word).matches(text: around),
          isTrue,
          reason: words,
        );
        expect(
          _rule(words, match: RuleMatch.exact).matches(text: words),
          isTrue,
          reason: words,
        );
        expect(_rule(words).matches(text: 'x'), isFalse, reason: words);
      }
      // Characters nobody can see aren't words.
      expect(foldText('\u200B \u200F'), isEmpty);
      expect(_rule('\u200B \u200F').matches(text: 'a'), isFalse);
    });
  });

  test('alike posts score high, different ones low', () {
    const spam = 'WIN a FREE radio now at example dot com code 1234';
    expect(
      likeness(spam, 'Win a free radio NOW at example dot com, code 9876!'),
      greaterThan(0.9),
    );
    expect(
      likeness(spam, 'Anyone near the north gate tonight?'),
      lessThan(0.3),
    );
    expect(likeness('ok', 'ok'), 1);
    expect(likeness('ok', 'no'), 0);
    expect(likeness('', ''), 1);
  });

  test('a thumbs up, a number, a position or a link is only like itself', () {
    final contact = ContactLink(
      name: 'Bob',
      publicKey: PublicKey(List.generate(32, (i) => i * 7 % 256)),
      type: NodeType.chat,
    ).url;
    final other = ContactLink(
      name: 'Zoe',
      publicKey: PublicKey(List.generate(32, (i) => i * 13 % 256)),
      type: NodeType.chat,
    ).url;
    for (final (one, another) in [
      ('👍', '🎉🎉'),
      ('73', '88'),
      ('…', '?'),
      (
        positionText(const LatLng(35.2271, -80.8431)),
        positionText(const LatLng(47.1, 8.12345)),
      ),
      (contact, other),
      (photoCaption(0x1234abcd), photoCaption(0x1234abce)),
    ]) {
      expect(likeness(one, one), 1, reason: one);
      expect(likeness(one, another), 0, reason: '$one and $another');
    }
  });

  group('with a radio', () {
    late MeshDatabase db;
    late MeshStore store;
    late MessageFilters filters;
    late String radio;
    var at = 0;

    setUp(() async {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      filters = MessageFilters(store);
      final self = decodeFrame(selfInfoFrame(name: 'Me')) as SelfInfo;
      await store.rememberRadio(self);
      radio = self.publicKey.hex;
    });
    tearDown(() => db.close());

    Future<Message> receive(String text) async => (await store.saveIncoming(
      radio,
      channelPost(text, ++at),
      judge: filters.judge,
    ))!;
    Future<String?> reason(Message m) async =>
        (await store.message(m.id))!.hiddenBy;

    test('nothing is hidden until a filter is set', () async {
      expect((await receive('Ann: buy buy buy')).hiddenBy, isNull);
    });

    test('a rule hides new posts and old ones, and lets go again', () async {
      final old = await receive('Ann: big sale today');
      await filters.saveRule(_rule('sale'));
      await filters.reapply();
      expect(await reason(old), 'rule:sale');
      final fresh = await receive('Bob: SALE');
      expect(hiddenReason(fresh), (kind: HiddenKind.rule, words: 'sale'));

      await filters.saveRule(_rule('sale', on: false));
      await filters.reapply();
      expect(await reason(old), isNull);
      expect(await reason(fresh), isNull);
      expect((await filters.setup()).rules, hasLength(1));
      await filters.removeRule(1);
      expect((await filters.setup()).rules, isEmpty);
    });

    test(
      'an SOS always shows; a mention only yields to your own rule',
      () async {
        await filters.saveRule(_rule('help'));
        expect((await receive('Ann: SOS help me')).hiddenBy, isNull);
        expect(
          (await receive('Ann: @[Me] can you help')).hiddenBy,
          'rule:help',
        );

        final spam = await receive('Bob: cheap antennas at my shop today');
        await filters.markSpam(spam);
        expect(
          (await receive('Bob: @[Me] cheap antennas at my shop today'))
              .hiddenBy,
          isNull,
        );
      },
    );

    test('marking spam hides it and what is like it, until told no', () async {
      final a = await receive('Bob: cheap antennas at my shop today only 20');
      final b = await receive('Eve: Cheap ANTENNAS at my shop today only 15!');
      final c = await receive('Ann: my antenna fell over in the storm');
      await filters.markSpam(a);
      expect(await reason(a), 'marked');
      expect(await reason(b), 'alike');
      expect(await reason(c), isNull);
      expect(
        (await receive('Zed: cheap antennas at my shop today only 9')).hiddenBy,
        'alike',
      );

      await filters.show((await store.message(b.id))!);
      expect(await reason(b), '');
      expect(await reason(a), 'marked');
      expect(
        (await receive('Eve: Cheap ANTENNAS at my shop today only 15!'))
            .hiddenBy,
        isNull,
      );

      await filters.forgetMarked();
      expect(await reason(a), isNull);
      expect((await filters.setup()).spam, isEmpty);
    });

    test('repeats hide from the third copy on, when that is on', () async {
      await setSpamFilter(store, on: true);
      await filters.reapply();
      final copies = [
        for (var i = 0; i < 4; i++) await receive('Ann: test test'),
      ];
      expect(
        [for (final m in copies) m.hiddenBy],
        [null, null, 'repeat', 'repeat'],
      );
      await setSpamFilter(store, on: false);
      await filters.reapply();
      expect(await reason(copies.last), isNull);
    });

    test('a post you said to show stays shown', () async {
      await filters.saveRule(_rule('sale'));
      final m = await receive('Ann: sale');
      await filters.show(m);
      await filters.saveRule(_rule('sal'));
      await filters.reapply();
      expect(await reason(m), '');
    });

    test('check-ins are never hidden for looking like one marked', () async {
      const checkIn = "Check-in: I'm OK. Position unknown.";
      await filters.markSpam(await receive('Bob: $checkIn'));
      expect((await receive('Ann: $checkIn')).hiddenBy, isNull);
      expect(
        (await receive(
          'Zed: Missed check-in. No reply from me. '
          'Last known position unknown.',
        )).hiddenBy,
        isNull,
      );
    });

    test('an SOS can’t be marked as spam', () async {
      final sos = await receive('Ann: SOS - I need help. Position unknown.');
      await filters.markSpam(sos);
      expect(await reason(sos), isNull);
      expect((await filters.setup()).spam, isEmpty);
      expect(canHide(sos), isFalse);
      expect(canHide(await receive('Ann: hello')), isTrue);
    });

    test('two changes at once both last', () async {
      await Future.wait([
        filters.saveRule(_rule('one')),
        filters.saveRule(_rule('two', id: 2)),
        filters.saveRule(_rule('three', id: 3)),
      ]);
      await Future.wait([
        filters.saveRule(_rule('one', on: false)),
        filters.saveRule(_rule('three', id: 3, on: false)),
      ]);
      expect(
        [for (final r in (await filters.setup()).rules) (r.words, r.on)],
        [('one', false), ('two', true), ('three', false)],
      );
    });

    test('a removed rule comes back in its own place', () async {
      for (final id in [1, 2, 3]) {
        await filters.saveRule(_rule('word $id', id: id));
      }
      await filters.removeRule(2);
      expect([for (final r in (await filters.setup()).rules) r.id], [1, 3]);
      await filters.saveRule(_rule('word 2', id: 2));
      expect([for (final r in (await filters.setup()).rules) r.id], [1, 2, 3]);
    });

    test('a failed run doesn’t stop the next one', () async {
      final m = await receive('Ann: sale');
      final flaky = MessageFilters(_FailsOnce(db));
      await flaky.saveRule(_rule('sale'));
      await expectLater(flaky.reapply(), throwsStateError);
      await flaky.reapply();
      expect(await reason(m), 'rule:sale');
    });

    test('what you decide while posts are gone through lasts', () async {
      final busy = _Interrupted(db);
      final filters = MessageFilters(busy);
      final one = await receive('Ann: sale one');
      final two = await receive('Bob: cheap antennas at my shop today');
      final three = await receive('Cat: sale three');
      await filters.saveRule(_rule('sale'));
      await filters.reapply();
      final hidden = (await store.message(one.id))!;

      await filters.saveRule(_rule('sal'));
      busy.then = () async {
        await filters.show(hidden);
        await store.setHiddenBy({two.id: 'marked'});
      };
      await filters.reapply();
      expect(await reason(one), '');
      expect(await reason(two), 'marked');
      expect(await reason(three), 'rule:sal');
    });

    test('hiding a post again undoes showing it, whatever hid it', () async {
      await setSpamFilter(store, on: true);
      await filters.saveRule(_rule('sale'));
      final byRule = await receive('Ann: sale');
      final repeated = [
        for (var i = 0; i < 3; i++) await receive('Ann: test test'),
      ].last;
      final marked = await receive('Bob: cheap antennas at my shop today');
      await filters.markSpam(marked);
      final alike = await receive('Eve: Cheap antennas at my shop today!');
      final before = {
        for (final m in [byRule, repeated, marked, alike])
          m.id: await reason(m),
      };
      expect(before.values, ['rule:sale', 'repeat', 'marked', 'alike']);

      for (final id in before.keys) {
        final m = (await store.message(id))!;
        await filters.show(m);
        expect(await reason(m), '');
        await filters.hideAgain(m);
        expect({
          for (final id in before.keys) id: (await store.message(id))!.hiddenBy,
        }, before);
        final setup = await filters.setup();
        expect(setup.spam, [marked.body]);
        expect(setup.fine, isEmpty);
      }
    });

    test('hiding again leaves a post alone when nothing hides it', () async {
      await filters.saveRule(_rule('sale'));
      final m = await receive('Ann: sale');
      await filters.show(m);
      await filters.removeRule(1);
      await filters.hideAgain(m);
      expect(await reason(m), isNull);
    });

    test('saying one copy isn’t spam keeps the one you marked', () async {
      final marked = await receive('Bob: cheap antennas at my shop today');
      final copy = await receive('Eve: cheap antennas at my shop today');
      await filters.markSpam(marked);
      await filters.show((await store.message(copy.id))!);
      expect(await reason(copy), '');
      expect(await reason(marked), 'marked');
      expect((await filters.setup()).spam, hasLength(1));
    });

    test(
      'the same post days apart isn’t a repeat, even in one delivery',
      () async {
        await setSpamFilter(store, on: true);
        const day = 24 * 60 * 60;
        for (var i = 0; i < 4; i++) {
          final m = await store.saveIncoming(
            radio,
            channelPost('Ann: Net tonight at 8', 1000 + i * day),
            judge: filters.judge,
          );
          expect(m!.hiddenBy, isNull, reason: 'day $i');
        }
      },
    );

    test('posts that came in unjudged are gone through when asked', () async {
      await filters.saveRule(_rule('sale'));
      await filters.reapply();
      final m = (await store.saveIncoming(
        radio,
        channelPost('Ann: old sale', ++at),
      ))!;
      await filters.reapply();
      expect(await reason(m), isNull);
      await filters.judgeAgain();
      await filters.reapply();
      expect(await reason(m), 'rule:sale');
    });

    test('many posts and examples don’t hold up the screen', () async {
      const words = ['hill', 'net', 'relay', 'camp', 'storm', 'gate', 'road'];
      String text(int i) => [
        for (var n = 0; n < 16; n++) words[(i * 31 + n * n * (i % 5 + 1)) % 7],
      ].join(' ');
      await db.batch(
        (b) => b.insertAll(db.messages, [
          for (var i = 0; i < 2000; i++)
            MessagesCompanion.insert(
              radioKey: radio,
              kind: MessageKind.channel,
              thread: 'c:${i % 3}',
              outgoing: false,
              body: 'sale $i ${text(i)}',
              senderName: const Value('Ann'),
              sentAt: i,
              storedAt: i,
              status: MessageStatus.received,
            ),
        ]),
      );
      await store.saveSetting(
        filterExamplesSetting,
        jsonEncode({
          'spam': [for (var i = 0; i < 200; i++) 'cheap antennas ${text(i)}'],
          'fine': <String>[],
        }),
      );
      await filters.saveRule(_rule('sale 1999'));
      var turns = 0;
      final screen = Timer.periodic(Duration.zero, (_) => turns++);
      await filters.reapply();
      screen.cancel();
      expect(turns, greaterThan(20));
      final last = await store.newestChannelPosts(1);
      expect(last.single.hiddenBy, 'rule:sale 1999');
    });

    group('trying a rule', () {
      test('counts what it would hide and shows the newest three', () async {
        for (final text in [
          'Ann: sale one',
          'Ann: hello',
          'Bob: sale two',
          'Bob: SOS sale',
          'Cat: sale three',
          'Dan: sale four',
        ]) {
          await receive(text);
        }
        final posts = await filters.postsToTry();
        final trial = await posts.tryOut(_rule('sale', on: false));
        expect((trial.hidden, trial.total), (4, 6));
        expect(
          [for (final m in trial.examples) m.body],
          ['sale four', 'sale three', 'sale two'],
        );
        final nothing = await posts.tryOut(_rule(' '));
        expect(nothing.hidden, 0);
        expect(nothing.examples, isEmpty);
      });

      test('leaves out blocked people and posts you said to show', () async {
        await filters.saveRule(_rule('sale'));
        final shown = await receive('Ann: sale');
        await filters.show(shown);
        await receive('Bob: sale');
        await receive('Cat: sale');
        await store.saveSetting(MeshStore.blockedNamesSetting, '["Bob"]');
        final trial = await (await filters.postsToTry()).tryOut(_rule('sale'));
        expect((trial.hidden, trial.total), (1, 2));
        expect(trial.examples.single.senderName, 'Cat');
      });
    });

    test('damaged settings hide nothing', () async {
      await store.saveSetting(filterRulesSetting, '{not json');
      await store.saveSetting(filterExamplesSetting, '[1, 2]');
      expect((await receive('Ann: hi')).hiddenBy, isNull);
      expect((await filters.setup()).hidesNothing, isTrue);
    });
  });
}
