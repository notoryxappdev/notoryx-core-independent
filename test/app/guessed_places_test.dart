// Guesses where nodes without a position are.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/guessed_places.dart';
import 'package:notoryx_core/app/range_rings.dart';
import 'package:notoryx_core/app/remembered_nodes.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  final now = DateTime.utc(2026, 12, 29, 9);
  const at = LatLng(46.5, 8.25);

  RememberedNode relay(String key, LatLng? where) => RememberedNode(
    publicKey: key,
    name: 'Relay $key',
    type: NodeType.repeater,
    position: where,
    heardAt: now,
  );
  RememberedNode sam({Duration ago = Duration.zero, LatLng? where}) =>
      RememberedNode(
        publicKey: 'ee01',
        name: 'Sam',
        type: NodeType.chat,
        heardAt: now.subtract(ago),
        position: where,
      );

  List<GuessedPlace> guess(
    List<RememberedNode> nodes,
    List<String> hops, {
    Duration ago = Duration.zero,
  }) => guessPlaces(
    nodes: nodes,
    hops: {
      'ee01': {for (final h in hops) h: now.subtract(ago)},
    },
    now: now,
  );

  test('one repeater: near it, always at the same spot', () {
    final nodes = [relay('a1', at), sam()];
    final one = guess(nodes, ['a1']).single;
    expect(metresBetween(one.about, at), closeTo(guessFromOne, 1));
    expect(one.near, ['Relay a1']);
    expect(one.better, isFalse);
    expect(guess(nodes, ['a1']).single.about, one.about);
    expect(one.digits, startsWith('~'));
  });

  test('two or more: about the middle of them', () {
    const other = LatLng(46.6, 8.25);
    final two = guess(
      [relay('a1', at), relay('b2', other), sam()],
      ['a1', 'b2'],
    ).single;
    expect(two.better, isTrue);
    expect(
      metresBetween(two.about, const LatLng(46.55, 8.25)),
      inInclusiveRange(79, 122),
    );
  });

  test('the middle is right where the longitude starts over', () {
    final m = middleOf(const [LatLng(10, 179.9), LatLng(10, -179.7)]);
    expect(m.longitude, closeTo(-179.9, 1e-6));
  });

  test('a repeater too far from the rest is left out', () {
    final g = guess(
      [
        relay('a1', at),
        relay('b2', const LatLng(46.6, 8.25)),
        relay('c3', const LatLng(50, 8.25)),
        sam(),
      ],
      ['a1', 'b2', 'c3'],
    ).single;
    expect(g.near, unorderedEquals(['Relay a1', 'Relay b2']));
  });

  test('a short ID that several repeaters have says nothing', () {
    expect(
      guess([relay('a1aa', at), relay('a1bb', at), sam()], ['a1']),
      isEmpty,
    );
    expect(
      guess([relay('a1aa', at), relay('a1bb', null), sam()], ['a1']),
      isEmpty,
    );
  });

  test('no guess without a place to go by, or when it was too long ago', () {
    expect(guess([relay('a1', null), sam()], ['a1']), isEmpty);
    expect(guess([relay('a1', at), sam()], []), isEmpty);
    expect(guess([relay('a1', at), sam(where: at)], ['a1']), isEmpty);
    expect(
      guess([relay('a1', at), sam(ago: const Duration(hours: 25))], ['a1']),
      isEmpty,
    );
    expect(
      guess([relay('a1', at), sam()], ['a1'], ago: const Duration(hours: 25)),
      isEmpty,
    );
  });

  group('the repeater next to a node', () {
    String? note(
      String? raw,
      String hop,
      DateTime at, {
      String node = 'ee01',
    }) => withNearestHop(raw, nodeKey: node, hop: hop, now: at);

    test('is written once an hour, and forgotten after a day', () {
      final first = note(null, 'a1', now)!;
      expect(note(first, 'a1', now.add(const Duration(minutes: 5))), isNull);
      expect(
        note(first, 'a1', now.add(const Duration(minutes: 61))),
        isNotNull,
      );
      final later = note(first, 'b2', now.add(const Duration(hours: 25)))!;
      expect(later, contains('b2'));
      expect(later, isNot(contains('a1')));
    });

    test('the list stays short', () {
      String? raw;
      for (var i = 0; i < 520; i++) {
        raw = note(raw, 'a1', now.add(Duration(seconds: i)), node: 'n$i');
      }
      expect('"a1"'.allMatches(raw!), hasLength(500));
      expect(raw, isNot(contains('"n0"')));
      expect(raw, contains('"n519"'));
    });

    test('junk is started over', () {
      expect(note('nope', 'a1', now), contains('a1'));
    });
  });

  test('the last hop of the radio’s route is the one nearest the node', () {
    Contact contact(int length, List<int> path) => Contact(
      radioKey: 'r',
      publicKey: 'ee01',
      type: 1,
      flags: 0,
      outPathLength: length,
      outPath: Uint8List.fromList(path),
      name: 'Sam',
      lastAdvert: 0,
      lastModified: 0,
    );
    expect(lastHopOf(contact(-1, [])), isNull);
    expect(lastHopOf(contact(0xFF, [])), isNull);
    expect(lastHopOf(contact(0, [])), isNull);
    expect(lastHopOf(contact(2, [0xA1, 0xB2])), 'b2');
    expect(lastHopOf(contact(0x42, [0xA1, 0xB2, 0xC3, 0xD4])), 'c3d4');
    expect(lastHopOf(contact(3, [0xA1])), isNull);
  });
}
