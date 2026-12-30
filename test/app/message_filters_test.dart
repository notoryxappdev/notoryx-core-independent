import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/spam_filter.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

FilterRule _rule(
  String words, {
  RuleField field = RuleField.text,
  RuleMatch match = RuleMatch.contains,
  bool on = true,
}) => FilterRule(id: 1, words: words, field: field, match: match, on: on);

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

    test('damaged settings hide nothing', () async {
      await store.saveSetting(filterRulesSetting, '{not json');
      await store.saveSetting(filterExamplesSetting, '[1, 2]');
      expect((await receive('Ann: hi')).hiddenBy, isNull);
      expect((await filters.setup()).hidesNothing, isTrue);
    });
  });
}
