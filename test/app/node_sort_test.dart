import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/node_sort.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final now = DateTime(2026, 12, 30, 12);
  DateTime ago(int hours) => now.subtract(Duration(hours: hours));
  int seconds(DateTime? time) =>
      time == null ? 0 : time.millisecondsSinceEpoch ~/ 1000;

  Contact contact(
    String name, {
    bool favourite = false,
    int hops = pathUnknown,
    DateTime? advert,
    DateTime? radio,
    String? key,
  }) => Contact(
    radioKey: 'aa',
    publicKey: key ?? name,
    name: name,
    type: NodeType.chat.value,
    flags: favourite ? 1 : 0,
    outPathLength: hops,
    outPath: Uint8List(0),
    lastAdvert: seconds(advert),
    lastModified: seconds(radio),
  );

  group('last heard', () {
    test('is when this phone heard them, if it did', () {
      // Their own clock says yesterday, and this phone heard them just now.
      final c = contact('Ann', advert: ago(24), radio: ago(1));
      expect(contactHeard(c, ago(1), now), ago(1));
    });

    test('is otherwise the time in their advert, if it can be true', () {
      expect(contactHeard(contact('Ann', advert: ago(5)), null, now), ago(5));
      for (final wrong in [
        null,
        DateTime.utc(1970, 1, 2),
        now.add(const Duration(days: 40)),
      ]) {
        expect(contactHeard(contact('Ann', advert: wrong), null, now), isNull);
      }
    });

    test('counts what the radio heard while this phone was away', () {
      final c = contact('Ann', advert: ago(3), radio: ago(2));
      expect(contactHeard(c, ago(90), now), ago(3));
    });

    test('does not believe a clock ahead of the radio', () {
      final c = contact(
        'Ann',
        advert: now.add(const Duration(hours: 9)),
        radio: ago(2),
      );
      expect(contactHeard(c, ago(90), now), ago(2));
    });

    test('does not take a change made here for hearing them', () {
      final c = contact('Ann', advert: ago(100), radio: ago(1));
      expect(contactHeard(c, ago(90), now), ago(90));
    });
  });

  group('order', () {
    final contacts = [
      contact('bo', hops: 2, advert: ago(1)),
      contact('Ann', advert: ago(50)),
      contact('Élan', hops: 0),
      contact('dee', hops: 2, advert: ago(9)),
      contact('Zoe', favourite: true, hops: 3, advert: ago(70)),
      contact('Yan', favourite: true),
    ];
    List<String> names(NodeSort sort) => [
      for (final c in sortContacts(
        contacts,
        sort,
        heard: (c) => contactHeard(c, null, now),
      ))
        c.name,
    ];

    test('by name, whatever the capitals and accents', () {
      expect(names(NodeSort.name), ['Yan', 'Zoe', 'Ann', 'bo', 'dee', 'Élan']);
    });

    test('by last heard, the unknown last', () {
      expect(names(NodeSort.heard), ['Zoe', 'Yan', 'bo', 'dee', 'Ann', 'Élan']);
    });

    test('by fewest hops, those without a route last', () {
      expect(names(NodeSort.hops), ['Zoe', 'Yan', 'Élan', 'bo', 'dee', 'Ann']);
    });

    test('two hops are two hops whatever the size of their IDs', () {
      final sorted = sortContacts(
        [contact('three', hops: 3), contact('two', hops: 0x40 | 2)],
        NodeSort.hops,
        heard: (_) => null,
      );
      expect([for (final c in sorted) c.name], ['two', 'three']);
    });

    test('the same name twice keeps its order', () {
      for (final list in [
        [contact('Ann', key: '01'), contact('Ann', key: '02')],
        [contact('Ann', key: '02'), contact('Ann', key: '01')],
      ]) {
        final sorted = sortContacts(list, NodeSort.name, heard: (_) => null);
        expect([for (final c in sorted) c.publicKey], ['01', '02']);
      }
    });
  });

  test('the choice is kept', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    await setNodeSort(store, NodeSort.hops);
    expect(await store.setting(nodeSortKey), 'hops');
  });
}
