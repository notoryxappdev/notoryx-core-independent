import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/lookalike.dart';
import 'package:notoryx_core/app/text_folding.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import 'dart:typed_data';

Contact _contact(
  String key,
  String name, {
  bool favourite = false,
  NodeType type = NodeType.chat,
}) => Contact(
  radioKey: 'r',
  publicKey: key,
  name: name,
  type: type.value,
  flags: favourite ? 1 : 0,
  outPathLength: 0,
  outPath: Uint8List(0),
  lastAdvert: 0,
  lastModified: 0,
);

void main() {
  test('capitals, accents and spaces don’t matter', () {
    expect(foldText('  Café   CRÈME '), 'cafe creme');
    expect(foldText('Straße Øst'), 'strasse ost');
    // The same accent, typed as its own character.
    expect(foldText('Cafe\u0301'), foldText('Café'));
  });

  test('borrowed letters and hidden characters don’t either', () {
    expect(foldText('ϹrурtО'), 'crypto'); // Greek and Cyrillic
    expect(foldText('c\u200Br\u00ADypto'), 'crypto');
    expect(foldText('ＦＲＥＥ'), 'free'); // full width
    expect(foldText('𝐅𝐫𝐞𝐞 𝟙𝟎'), 'free 10'); // styled
    expect(foldText('Ⓕⓡⓔⓔ'), 'free');
  });

  test('plain text only loses its capitals and spare spaces', () {
    final ascii = String.fromCharCodes([for (var c = 33; c < 127; c++) c]);
    expect(foldText(ascii), ascii.toLowerCase());
    expect(foldText('a\tb\n\n c'), 'a b c');
  });

  test('other scripts stay readable', () {
    expect(foldText('山の天気'), '山の天気');
    expect(foldedWords('Привет, мир!'), hasLength(2));
    expect(foldedWords('one, two… three 🙂'), ['one', 'two', 'three']);
  });

  group('lookalike names', () {
    test('the same name, borrowed letters and one slip count', () {
      expect(looksAlike('Alice', 'alice'), isTrue);
      expect(looksAlike('Аlice', 'Alice'), isTrue); // Cyrillic A
      expect(looksAlike('A1ice', 'Alice'), isTrue);
      expect(looksAlike('Alicce', 'Alice'), isTrue);
      expect(looksAlike('Alcie', 'Alice'), isTrue);
      expect(looksAlike('Basecarnp', 'Basecamp'), isTrue);
    });

    test('different names, short names and numbered sets don’t', () {
      expect(looksAlike('Tom', 'Tim'), isFalse);
      expect(looksAlike('Alice', 'Alina'), isFalse);
      expect(looksAlike('Relay 1', 'Relay 2'), isFalse);
      expect(looksAlike('Relay', 'Relay 2'), isFalse);
      expect(looksAlike('🙂', '🙃'), isFalse);
      expect(looksAlike('', ''), isFalse);
      expect(looksAlike('1', '2'), isFalse);
    });

    test('only a favourite of the same kind is protected', () {
      final found = lookalikes([
        _contact('a', 'Alice', favourite: true),
        _contact('b', 'Alice'),
        _contact('c', 'Alice', type: NodeType.repeater),
        _contact('d', 'A1ice', favourite: true),
        _contact('e', 'Bob'),
        _contact('f', 'Bob'),
      ]);
      expect(found.keys, ['b']);
      expect(found['b']!.publicKey, 'a');
    });

    test('a name you said is fine is quiet until it changes', () {
      final contacts = [
        _contact('a', 'Alice', favourite: true),
        _contact('b', 'Alice'),
      ];
      expect(lookalikes(contacts, known: {'b': 'Alice'}), isEmpty);
      expect(lookalikes(contacts, known: {'b': 'Alicia'}).keys, ['b']);
    });
  });
}
