import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/chat_mark.dart';
import 'package:notoryx_core/app/chat_send.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/short_letters.dart';
import 'package:notoryx_core/app/text_folding.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/heard_rig.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('letters that look the same are swapped, others never', () {
    expect(withShortLetters('Встреча у моста'), 'Bcтpeчa y мocтa');
    expect(withShortLetters('Ёлка Зима Ьъ'), 'Ёлкa Зимa Ьъ');
    expect(withShortLetters('Їжак і Ірина'), 'Їжaк i Ipинa');
    expect(withShortLetters('ЈА сам'), 'JA caм');
    expect(withShortLetters('Hello'), 'Hello');
    const text = 'Сегодня вечером встречаемся около старого моста у реки';
    final saved =
        utf8.encode(text).length - utf8.encode(withShortLetters(text)).length;
    expect(saved, greaterThan(utf8.encode(text).length ~/ 6));
    expect(foldText(withShortLetters(text)), foldText(text));
  });

  test('nothing others read by its exact words is touched', () {
    for (final text in [
      'SOS помогите у моста',
      'СОС у моста',
      'Check-in: все хорошо',
      '👍 re "Встреча у моста"',
      '!погода Москва',
      'Место встречи 📍 46.50000,-121.25000',
      'ѕоѕ а',
    ]) {
      expect(withShortLetters(text), text);
    }
    expect(
      withShortLetters('@[Сосна] ] у https://пример.рф/сон в #сосна сон'),
      '@[Сосна] ] y https://пример.рф/сон в #сосна coн',
    );
    expect(withShortLetters('Fwd Сосна: сон'), 'Fwd Сосна: coн');
  });

  test('a voice and a translator get the letters back', () {
    for (final text in [
      'Встреча у моста сегодня',
      'НЕТ мест',
      'Привет, как дела @[Sam]',
    ]) {
      expect(withFullLetters(withShortLetters(text)), text);
    }
    expect(withFullLetters('Radio на HET'), 'Radio на HET');
    expect(withFullLetters('Plain text'), 'Plain text');
  });

  group('in a chat', () {
    late HeardRig rig;
    late String mark;
    setUp(() async {
      rig = await HeardRig.open();
      mark = (await chatMark(rig.store, rig.key, rig.alice))!;
    });
    Connected connected() =>
        rig.container.read(connectionProvider) as Connected;

    test('only where it is on, once, and stored as sent', () async {
      const text = 'Встреча у моста';
      await sendToThread(connected(), rig.store, rig.alice, text);
      await setShortLetters(rig.store, mark, on: true);
      await sendToThread(connected(), rig.store, rig.alice, text);
      final all = await rig.store
          .watchThread(rig.key, rig.alice, newest: 10)
          .first;
      expect([for (final m in all) m.body], [text, withShortLetters(text)]);
      await setShortLetters(rig.store, mark, on: false);
      expect(await asSentIn(rig.store, rig.key, rig.alice, text), text);
    });

    test('more fits in one message', () async {
      final text = 'она ' * 24;
      expect(utf8.encode(text).length, greaterThan(maxDirectTextBytes));
      Future<bool> fits() => fitsOneMessage(
        rig.store,
        rig.alice,
        text,
        radioKey: rig.key,
        radioName: 'Base',
      );
      expect(await fits(), isFalse);
      await setShortLetters(rig.store, mark, on: true);
      expect(await fits(), isTrue);
    });

    test('search and own filter rules still find such words', () async {
      await rig.post('Bob: ${withShortLetters('Встреча у старого МОСТА')}');
      Future<int> found(String query) async =>
          (await rig.store.searchMessages(rig.key, query)).length;
      expect(await found('моста'), 1);
      expect(await found('встреча у'), 1);
      expect(await found('река'), 0);
      expect(await found('bob'), 1);
      expect(
        FilterRule(
          id: 1,
          words: 'Встреча',
        ).matches(sender: 'Bob', text: withShortLetters('Встреча у моста')),
        isTrue,
      );
    });
  });
}
