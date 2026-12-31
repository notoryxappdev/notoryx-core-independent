import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/path_walk.dart';
import 'package:notoryx_core/data/data.dart';

WalkNode node(String key, String name, [double? lat, double? lon]) => (
  publicKey: key.padRight(64, '0'),
  name: name,
  at: lat == null ? null : LatLng(lat, lon!),
  unproven: false,
);

/// The same node, from a file nobody signed.
WalkNode imported(WalkNode n) =>
    (publicKey: n.publicKey, name: n.name, at: n.at, unproven: true);

const here = (label: 'You', at: LatLng(35, -80));
const there = (label: 'Sam', at: LatLng(35.4, -80));

void main() {
  test('one match is confirmed, and one without a position is kept', () {
    final walk = buildWalk(
      start: here,
      hops: ['A1', 'b2', 'c3'],
      end: there,
      nodes: [node('a1', 'Ridge Relay', 35.1, -80), node('b2', 'Barn')],
    );
    expect(
      [for (final s in walk.stops) (s.label, s.match)],
      [
        ('You', StopMatch.end),
        ('Ridge Relay', StopMatch.confirmed),
        ('Barn', StopMatch.noPosition),
        ('C3', StopMatch.unknown),
        ('Sam', StopMatch.end),
      ],
    );
    expect(walk.places, 3);
    // From Ridge Relay the line goes on to Sam, as a guess.
    expect([for (final l in walk.lines) l.guessed], [false, true]);
    expect(walk.lines.last.from, const LatLng(35.1, -80));
    expect(walk.lines.last.to, there.at);
  });

  test('a node nothing vouches for is a guess at most', () {
    final walk = buildWalk(
      start: here,
      hops: ['a1', 'b2', 'c3'],
      end: there,
      nodes: [
        imported(node('a1', 'Fake', 35.1, -80)),
        imported(node('b2', 'Barn')),
        imported(node('c3aa', 'Fake too', 35.1, -80)),
        node('c3bb', 'Heard', 35.3, -80),
      ],
    );
    expect(
      [for (final s in walk.stops) (s.label, s.match, s.unproven)],
      [
        ('You', StopMatch.end, false),
        ('Fake', StopMatch.likely, true),
        ('Barn', StopMatch.noPosition, true),
        ('Heard', StopMatch.likely, false),
        ('Sam', StopMatch.end, false),
      ],
    );
    expect(walk.lines.first.guessed, isTrue);
  });

  test('a node on the far side of the world breaks nothing', () {
    final walk = buildWalk(
      start: (label: 'You', at: const LatLng(0, 0)),
      hops: ['a1'],
      end: there,
      nodes: [node('a1', 'Far', 0.5, 179.7)],
    );
    expect(walk.stops[1].match, StopMatch.unknown);
  });

  test('several with one ID: the nearest to the hop before, in range', () {
    final nodes = [
      node('a1ff', 'Far', 35.9, -80),
      node('a1aa', 'Near', 35.1, -80),
      node('b2aa', 'Other side', 50, 10),
      node('b2ff', 'Beyond', 52, 10),
    ];
    final walk = buildWalk(
      start: here,
      hops: ['a1', 'b2'],
      end: there,
      nodes: nodes,
    );
    expect(walk.stops[1].label, 'Near');
    expect(walk.stops[1].match, StopMatch.likely);
    expect(walk.stops[2].match, StopMatch.unknown);
    // With nothing to measure from they can't be told apart.
    final blind = buildWalk(
      start: (label: 'Someone', at: null),
      hops: ['a1'],
      end: (label: 'You', at: null),
      nodes: nodes,
    );
    expect(blind.stops[1].match, StopMatch.unknown);
  });

  test('a single match out of range is not believed', () {
    final walk = buildWalk(
      start: here,
      hops: ['a1'],
      end: there,
      nodes: [node('a1', 'Another country', 50, 10)],
      named: {'a1': 'Water tower'},
    );
    expect(walk.stops[1].match, StopMatch.unknown);
    expect(walk.stops[1].label, 'Water tower');
  });

  test('a hop without a position can be placed from those behind it', () {
    Contact contact(String key, double lat, List<int> path) => Contact(
      radioKey: 'r',
      publicKey: key.padRight(64, '0'),
      name: key,
      type: 1,
      flags: 0,
      outPathLength: path.length,
      outPath: Uint8List.fromList(path),
      latitude: lat,
      longitude: -80,
      lastAdvert: 0,
      lastModified: 0,
    );
    final contacts = [
      contact('01', 35.1, [0xA1]),
      contact('02', 35.3, [0x55, 0xA1]),
      contact('03', 40, [0xA1, 0x55]),
    ];
    final at = estimatedHopPosition('A1', contacts)!;
    expect(at.latitude, closeTo(35.2, 1e-9));
    expect(estimatedHopPosition('77', contacts), isNull);
    final walk = buildWalk(
      start: here,
      hops: ['a1'],
      end: there,
      nodes: [node('a1', 'Barn')],
      estimate: (id) => estimatedHopPosition(id, contacts),
    );
    expect(walk.stops[1].estimated, isTrue);
    expect(walk.stops[1].isSure, isFalse);
    expect(walk.lines.every((l) => l.guessed), isTrue);
  });

  test('the dot takes 1.1 s for a leg and rests 0.38 s at each stop', () {
    final walk = buildWalk(
      start: here,
      hops: ['a1'],
      end: there,
      nodes: [node('a1', 'Ridge Relay', 35.2, -80)],
    );
    expect(walk.length, const Duration(milliseconds: 2960));
    Duration ms(int v) => Duration(milliseconds: v);
    expect(walk.momentAt(Duration.zero).at, here.at);
    final half = walk.momentAt(ms(550));
    expect((half.stop, half.resting), (1, false));
    expect(half.at!.latitude, closeTo(35.1, 1e-9));
    expect(walk.momentAt(ms(1100)), (
      stop: 1,
      at: const LatLng(35.2, -80),
      resting: true,
    ));
    expect(walk.momentAt(ms(1479)).resting, isTrue);
    expect(walk.momentAt(ms(1500)).resting, isFalse);
    expect(walk.momentAt(ms(9999)).at, there.at);
    for (var i = 0; i <= walk.legs; i++) {
      final m = walk.momentAt(walk.timeOf(i));
      expect((m.stop, m.resting), (i, true));
    }
    expect(walk.timeOf(-3), Duration.zero);
    expect(const PathWalk([]).momentAt(Duration.zero).at, isNull);
  });

  test('lines more than one path uses are found, in either direction', () {
    final nodes = [
      node('a1', 'A', 35.1, -80),
      node('b2', 'B', 35.2, -80),
      node('c3', 'C', 35.2, -80.1),
    ];
    PathWalk walk(List<String> hops) =>
        buildWalk(start: here, hops: hops, end: there, nodes: nodes);
    expect(
      sharedLines([
        walk(['a1', 'b2']),
      ]),
      isEmpty,
    );
    expect(
      sharedLines([
        walk(['a1', 'b2']),
        walk(['a1', 'c3']),
      ]),
      hasLength(1),
    );
  });

  test('names for unknown hops are kept, trimmed and capped', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    await nameHop(store, 'r', 'A1', '  Water tower ');
    await nameHop(store, 'r', 'b2', 'x' * 100);
    final raw = (await store.setting('hop_labels:r'))!;
    expect(raw, contains('"a1":"Water tower"'));
    expect(raw, contains('"b2":"${'x' * maxHopLabelLength}"'));
    for (var i = 0; i < maxHopLabels + 5; i++) {
      await nameHop(store, 'r', i.toRadixString(16).padLeft(4, '0'), 'n');
    }
    expect(
      'n"'.allMatches((await store.setting('hop_labels:r'))!).length,
      maxHopLabels,
    );
    await store.saveSetting('hop_labels:s', 'not json');
    await nameHop(store, 's', 'a1', 'Sam');
    await nameHop(store, 's', 'a1', '');
    expect(await store.setting('hop_labels:s'), isNull);
  });
}
