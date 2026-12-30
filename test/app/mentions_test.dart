import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mentions.dart';
import 'package:notoryx_core/app/reactions.dart';

TextEditingValue typed(String text, [int? cursor]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: cursor ?? text.length),
);

void main() {
  group('an open mention', () {
    test('starts at an @ of its own', () {
      expect(openMention(typed('@')), (start: 0, typed: ''));
      expect(openMention(typed('hi @ri')), (start: 3, typed: 'ri'));
      expect(openMention(typed('hi (@ri')), (start: 4, typed: 'ri'));
      expect(openMention(typed('line\n@ri')), (start: 5, typed: 'ri'));
    });

    test('is not in an address, a finished mention or older text', () {
      expect(openMention(typed('mail me@example')), isNull);
      expect(openMention(typed('@[Ridge] hello')), isNull);
      expect(openMention(typed('@ri\nnext')), isNull);
      expect(openMention(typed('no mention')), isNull);
      expect(openMention(typed('')), isNull);
    });

    test('is the one at the cursor', () {
      expect(openMention(typed('@ri and @an', 3)), (start: 0, typed: 'ri'));
      expect(
        openMention(
          const TextEditingValue(
            text: '@ri',
            selection: TextSelection(baseOffset: 0, extentOffset: 3),
          ),
        ),
        isNull,
        reason: 'a selection is not typing',
      );
      expect(openMention(const TextEditingValue(text: '@ri')), isNull);
    });
  });

  group('names offered', () {
    List<String> names(
      String typed, {
      List<String> recent = const [],
      List<String> others = const [],
    }) => mentionNames(typed, recent: recent, others: others);

    test('put recent writers first, then the rest by name', () {
      expect(
        names('', recent: ['Zoe', 'Ann'], others: ['Carl', 'Ann', 'bob']),
        ['Zoe', 'Ann', 'bob', 'Carl'],
      );
    });

    test('match whatever way it is typed', () {
      const others = ['Élodie', '🏔 Ridge Runner', 'Marc', 'Ridge'];
      expect(names('elo', others: others), ['Élodie']);
      expect(names('RI', others: others), ['Ridge', '🏔 Ridge Runner']);
      expect(names('🏔', others: others), ['🏔 Ridge Runner']);
      expect(names('ridge r', others: others), ['🏔 Ridge Runner']);
      expect(names('run', others: others), ['🏔 Ridge Runner']);
      expect(names('idge', others: others), isEmpty);
    });

    test('put a match at the start before one further in', () {
      expect(names('ru', recent: ['Ridge Runner'], others: ['Ruth']), [
        'Ruth',
        'Ridge Runner',
      ]);
    });

    test('leave out names a mention cannot hold', () {
      expect(names('', others: ['a]b', ' ', 'x' * 33, 'ok']), ['ok']);
      for (final name in ['a[b', 'x' * 32]) {
        expect(canMention(name), isTrue);
        expect(parseReply('${mention(name)} hi')?.name, name);
      }
    });

    test('are only a few', () {
      final many = [for (var i = 10; i < 40; i++) 'Node $i'];
      expect(names('node', others: many), hasLength(mentionsOffered));
    });
  });

  test('picking a name keeps the text around it', () {
    final value = typed('hello @ri are you there', 9);
    final done = completeMention(value, openMention(value)!, 'Ridge Runner');
    expect(done.text, 'hello @[Ridge Runner] are you there');
    expect(done.selection.baseOffset, 'hello @[Ridge Runner] '.length);

    final end = typed('@');
    expect(completeMention(end, openMention(end)!, 'Ann').text, '@[Ann] ');
  });
}
