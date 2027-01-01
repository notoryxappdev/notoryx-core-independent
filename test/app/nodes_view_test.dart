import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/nodes_view.dart';
import 'package:notoryx_core/data/data.dart';

Contact _contact({bool favourite = false}) => Contact(
  radioKey: 'aa',
  publicKey: 'a1b2c3',
  name: 'Ridge Relay',
  type: 2,
  flags: favourite ? 1 : 0,
  outPathLength: 0,
  outPath: Uint8List(0),
  lastAdvert: 0,
  lastModified: 0,
);

void main() {
  test('a search finds part of a name or the start of a key', () {
    bool finds(String search) =>
        nodeMatches(search, name: 'Ridge Relay', key: 'A1b2c3');
    expect(finds(''), isTrue);
    expect(finds(' RELAY '), isTrue);
    expect(finds('a1B2'), isTrue);
    expect(finds('b2c3'), isFalse, reason: 'not the start');
    expect(finds('a1b2c3d4'), isFalse);
    expect(finds('a1 '), isTrue);
    // One letter would bring in a sixteenth of all nodes.
    expect(nodeMatches('a', name: 'Ridge', key: 'a1b2'), isFalse);
  });

  test('which part of the list a node is in', () {
    final now = DateTime(2027, 1, 10, 12);
    HeardPart part(Duration ago) =>
        heardPart(_contact(), now.subtract(ago), now);
    expect(part(const Duration(minutes: 59)), HeardPart.hour);
    expect(part(const Duration(minutes: -5)), HeardPart.hour);
    expect(part(const Duration(hours: 1)), HeardPart.day);
    expect(part(const Duration(hours: 24)), HeardPart.week);
    expect(part(const Duration(days: 7)), HeardPart.older);
    expect(heardPart(_contact(), null, now), HeardPart.unknown);
    expect(
      heardPart(_contact(favourite: true), null, now),
      HeardPart.favourites,
    );
  });
}
