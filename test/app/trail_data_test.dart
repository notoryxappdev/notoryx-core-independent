// Reading the map data service's answers, and the files trails are kept in.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/capped_fetch.dart';
import 'package:notoryx_core/app/trail_data.dart';

import '../support/trail_reply.dart';

Matcher fails(TrailReadProblem problem) => throwsA(
  isA<TrailReadException>().having((e) => e.problem, 'problem', problem),
);

void main() {
  test('trails and places are read from an answer', () {
    final read = readTrailReply(
      trailReply([
        way(1, [(46.5, 8.25), (46.51, 8.25), (46.51, 8.26)]),
        node(2, 46.52, 8.27, {'natural': 'peak', 'name': ' Pointy Peak '}),
        {
          'type': 'way',
          'id': 3,
          'center': {'lat': 46.53, 'lon': 8.28},
          'tags': {'tourism': 'alpine_hut', 'name': 'Ridge Hut'},
        },
        node(4, 46.5, 8.2, {'natural': 'peak'}), // No name.
        node(5, 46.5, 8.2, {'shop': 'bakery', 'name': 'Bread'}),
      ]),
    );
    expect(read.lines.count, 1);
    expect(read.lines.points, 3);
    expect(read.lines.at(2), const LatLng(46.51, 8.26));
    expect(read.places, const [
      TrailPlace(TrailPlaceKind.peak, 'Pointy Peak', LatLng(46.52, 8.27)),
      TrailPlace(TrailPlaceKind.hut, 'Ridge Hut', LatLng(46.53, 8.28)),
    ]);
  });

  test('ways a person may not walk on are left out', () {
    bool may(Map<String, String> tags) => mayWalk(tags);
    expect(may({}), isTrue);
    expect(may({'access': 'private'}), isFalse);
    expect(may({'access': 'no'}), isFalse);
    expect(may({'foot': 'no'}), isFalse);
    expect(may({'foot': 'private', 'access': 'yes'}), isFalse);
    // Closed to cars, open to walkers.
    expect(may({'access': 'no', 'foot': 'yes'}), isTrue);
    expect(may({'access': 'private', 'foot': 'designated'}), isTrue);

    expect(
      () => readTrailReply(
        trailReply([
          way(1, [(1, 1), (1, 2)], tags: {'highway': 'motorway'}),
          way(
            2,
            [(1, 1), (1, 2)],
            tags: {'highway': 'path', 'access': 'private'},
          ),
        ]),
      ),
      fails(TrailReadProblem.nothing),
    );
  });

  test('a missing or impossible point breaks the line, never joins it', () {
    final read = readTrailReply(
      trailReply([
        way(1, [(1, 1), (1, 2), null, (1, 3), (1, 4), (95, 0), (1, 5)]),
      ]),
    );
    expect(read.lines.count, 2);
    expect(read.lines.starts, [0, 2, 4]);
  });

  test('an answer the service gave up on is not used', () {
    final elements = [
      way(1, [(1, 1), (1, 2)]),
    ];
    expect(
      () => readTrailReply(
        trailReply(elements, remark: 'runtime error: Query timed out'),
      ),
      fails(TrailReadProblem.incomplete),
    );
  });

  test('an answer cut short anywhere is refused', () {
    final whole = trailReply([
      way(1, [(1, 1), (1, 2)]),
      node(2, 1, 1, {'natural': 'spring', 'name': r'Say "hi" \ there'}),
    ]);
    expect(readTrailReply(whole).places.single.name, r'Say "hi" \ there');
    for (var end = 0; end < whole.length; end++) {
      expect(
        () => readTrailReply(Uint8List.sublistView(whole, 0, end)),
        fails(TrailReadProblem.broken),
        reason: '$end',
      );
    }
  });

  test('nonsense is refused without crashing', () {
    for (final text in [
      '<html><body>Too many requests</body></html>',
      '[]',
      '{}',
      '{"elements": {}}',
      '{"elements": [1, 2], "x": }',
      '{"elements": [{"geometry": [,]}]}',
      '{"elements": ${'[' * 100000}',
      '}}}}',
    ]) {
      expect(
        () => readTrailReply(utf8.encode(text)),
        fails(TrailReadProblem.broken),
        reason: text.length > 60 ? text.substring(0, 60) : text,
      );
    }
    // Right shape, wrong things in it.
    expect(
      () => readTrailReply(
        utf8.encode(
          '{"elements": [1, null, "a", [2], {"tags": 3}, '
          '{"tags": {"highway": "path"}, "geometry": "no"}, '
          '{"tags": {"highway": 7}, "geometry": [1]}]}',
        ),
      ),
      fails(TrailReadProblem.nothing),
    );
    final random = math.Random(7);
    for (var i = 0; i < 300; i++) {
      final bytes = Uint8List.fromList([
        for (var n = 0; n < 200; n++) random.nextInt(256),
      ]);
      expect(() => readTrailReply(bytes), throwsA(isA<TrailReadException>()));
    }
  });

  test('the question asks for the box in south, west, north, east order', () {
    final query = trailQuery((
      south: -1.5,
      west: -2.25,
      north: 3,
      east: 4.123456789,
    ));
    expect(query, contains('(-1.500000,-2.250000,3.000000,4.123457)'));
    expect(query, startsWith('[out:json][timeout:90];'));
  });

  group('files', () {
    final lines = trailLines([
      [(46.5, 8.25), (46.5000001, 8.2500001), (-46.5, -8.25)],
      [(-90, -180), (90, 180)],
    ]);

    test('trails come back exactly', () {
      final back = unpackTrailLines(packTrailLines(lines))!;
      expect(back.latitudes, lines.latitudes);
      expect(back.longitudes, lines.longitudes);
      expect(back.starts, lines.starts);
    });

    test('a damaged trail file is refused without crashing', () {
      final good = packTrailLines(lines);
      expect(unpackTrailLines(const []), isNull);
      expect(unpackTrailLines(utf8.encode('not a trail file')), isNull);
      for (var end = 0; end < good.length; end++) {
        // Only the checksum at the very end can go missing unnoticed.
        final back = unpackTrailLines(good.sublist(0, end));
        if (back != null) expect(back.latitudes, lines.latitudes);
      }
      // Changes inside the packing too, where the checksum can't help.
      final inside = gzip.decode(good);
      for (var i = 0; i < inside.length; i++) {
        for (final value in [0, 0x7F, 0xFF]) {
          final changed = [...inside]..[i] = value;
          final back = unpackTrailLines(gzip.encode(changed));
          if (back == null) continue;
          expect(back.starts.last, back.points);
        }
      }
    });

    test('a file claiming a huge size is refused before room is made', () {
      final claim = gzip.encode([
        0x54, 0x52, 0x4C, 0x31, //
        1, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F,
      ]);
      expect(unpackTrailLines(claim), isNull);
    });

    test('places come back, and damaged ones are refused', () {
      const places = [
        TrailPlace(TrailPlaceKind.peak, 'Höchster', LatLng(46.5, 8.25)),
        TrailPlace(TrailPlaceKind.settlement, 'Valley', LatLng(-1, -2)),
      ];
      final packed = packTrailPlaces(places);
      expect(unpackTrailPlaces(packed), places);
      expect(unpackTrailPlaces(packed.sublist(0, 10)), isNull);
      expect(unpackTrailPlaces(gzip.encode(utf8.encode('{}'))), isNull);
      expect(
        unpackTrailPlaces(
          gzip.encode(utf8.encode('[["ufo","X",1,2],["peak","Y",99,2],3]')),
        ),
        isEmpty,
      );
    });

    test('unpacking stops at the limit', () {
      final bomb = gzip.encode(Uint8List(5000000));
      expect(bomb.length, lessThan(10000));
      expect(gunzipCapped(bomb, 1000000), isNull);
      expect(gunzipCapped(bomb, 5000000), hasLength(5000000));
    });
  });

  test('only lines in view are drawn, and never too many', () {
    final lines = trailLines([
      [(1, 1), (1, 2)],
      [(5, 5), (5, 6)],
      // Passes through the view with no point inside it.
      [(1.5, 0), (1.5, 9)],
    ]);
    const view = (south: 0.9, west: 1.2, north: 1.6, east: 1.4);
    expect(lines.within(view), hasLength(2));
    expect(lines.within(view, mostLines: 1), hasLength(1));
    expect(lines.within(view, mostPoints: 3), hasLength(1));
  });

  test('sizes of boxes', () {
    // One degree each way on the equator is close to 12,364 km².
    expect(
      boxSquareKm((south: 0, west: 0, north: 1, east: 1)),
      closeTo(12364, 2),
    );
    const box = (south: 60.0, west: 10.0, north: 60.1, east: 10.2);
    final wider = widerBox(box, 500);
    expect(boxHolds(wider, const LatLng(59.996, 10.1)), isTrue);
    expect(boxHolds(wider, const LatLng(60.05, 9.992)), isTrue);
    expect(boxHolds(wider, const LatLng(59.99, 10.1)), isFalse);
  });
}
