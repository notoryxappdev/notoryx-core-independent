// Reading GPX, KML and GeoJSON, writing them, and getting the same things
// back; plus input that is broken, huge or nonsense.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mini_xml.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/places_io.dart';

typedef _W = (String, double, double, double?, String);

_W _w(Waypoint w) => (w.name, w.latitude, w.longitude, w.elevation, w.note);

PlacesRead _read(String text) {
  final result = readPlaces(text);
  expect(result, isA<PlacesRead>(), reason: text);
  return result as PlacesRead;
}

PlacesReadProblem _problem(String text) {
  final result = readPlaces(text);
  expect(result, isA<PlacesReadFailed>(), reason: text);
  return (result as PlacesReadFailed).problem;
}

void main() {
  group('GPX', () {
    const gpx = '''
<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><name>Not a waypoint</name></metadata>
  <wpt lat="46.5" lon="8.25">
    <ele>1820.44</ele>
    <name>Hut &amp; spring</name>
    <desc><![CDATA[Water <all year>]]></desc>
  </wpt>
  <wpt lat="46.6" lon="8.3"><cmt>From the comment</cmt></wpt>
  <wpt lat="96" lon="8.3"><name>Off the planet</name></wpt>
  <wpt lon="8.3"><name>No latitude</name></wpt>
  <rte>
    <name>Ridge walk</name>
    <rtept lat="46.5" lon="8.25"><ele>1800</ele><name>Start</name></rtept>
    <rtept lat="bad" lon="8.26"/>
    <rtept lat="46.52" lon="8.27"/>
  </rte>
  <rte><name>One point only</name><rtept lat="1" lon="1"/></rte>
  <trk>
    <name>Morning</name>
    <trkseg>
      <trkpt lat="46.0" lon="8.0"><ele>500</ele><time>2026-12-30T08:00:00Z</time></trkpt>
      <trkpt lat="46.1" lon="8.1"/>
    </trkseg>
    <trkseg/>
    <trkseg>
      <trkpt lat="46.2" lon="8.2"/>
      <trkpt lat="46.3" lon="8.3"/>
      <trkpt lat="46.4" lon="8.4"/>
    </trkseg>
  </trk>
</gpx>''';

    test('reads waypoints with name, note and height', () {
      final read = _read(gpx);
      expect(read.format, PlacesFormat.gpx);
      expect(read.waypoints.map(_w), [
        ('Hut & spring', 46.5, 8.25, 1820.4, 'Water <all year>'),
        ('', 46.6, 8.3, null, 'From the comment'),
      ]);
    });

    test('reads routes, and tracks as one route for each stretch', () {
      final read = _read(gpx);
      expect(read.routes.map((r) => r.name), [
        'Ridge walk',
        'Morning',
        'Morning 2',
      ]);
      expect(read.routes[0].points, [
        PlacePoint(46.5, 8.25, elevation: 1800),
        PlacePoint(46.52, 8.27),
      ]);
      expect(read.routes[1].points.first, PlacePoint(46, 8, elevation: 500));
      expect(read.routes[2].points.length, 3);
    });

    test('counts what it had to leave out', () {
      // Two bad waypoints and the route with one point.
      expect(_read(gpx).skipped, 3);
    });

    test('reads names with a prefix on every tag', () {
      final read = _read(
        '<g:gpx xmlns:g="x"><g:wpt lat="1.5" lon="2.5">'
        '<g:name>Prefixed</g:name></g:wpt></g:gpx>',
      );
      expect(read.waypoints.map(_w), [('Prefixed', 1.5, 2.5, null, '')]);
    });
  });

  group('KML', () {
    const kml = '''
<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
<Document>
  <name>Not a place</name>
  <Folder>
    <Placemark>
      <name>Camp</name>
      <description>Flat &lt;dry&gt; ground</description>
      <Point><coordinates> 8.25,46.5,1820 </coordinates></Point>
    </Placemark>
    <Placemark>
      <name>Trail</name>
      <LineString><coordinates>
        8.0,46.0,500 8.1,46.1
        8.2 , 46.2
        999,46.3
      </coordinates></LineString>
    </Placemark>
    <Placemark>
      <name>Lake</name>
      <Polygon>
        <outerBoundaryIs><LinearRing><coordinates>
          8,46 8.1,46 8.1,46.1 8,46
        </coordinates></LinearRing></outerBoundaryIs>
        <innerBoundaryIs><LinearRing><coordinates>
          8.01,46.01 8.02,46.01 8.02,46.02 8.01,46.01
        </coordinates></LinearRing></innerBoundaryIs>
      </Polygon>
    </Placemark>
    <Placemark>
      <name>Both</name>
      <MultiGeometry>
        <Point><coordinates>9,47</coordinates></Point>
        <LineString><coordinates>9,47 9.1,47.1</coordinates></LineString>
      </MultiGeometry>
    </Placemark>
    <Placemark><name>Nowhere</name><Point><coordinates>x,y</coordinates></Point></Placemark>
    <Placemark><name>Short</name><LineString><coordinates>1,1</coordinates></LineString></Placemark>
  </Folder>
</Document>
</kml>''';

    test('reads points as waypoints, with longitude first', () {
      final read = _read(kml);
      expect(read.format, PlacesFormat.kml);
      expect(read.waypoints.map(_w), [
        ('Camp', 46.5, 8.25, 1820.0, 'Flat <dry> ground'),
        ('Both', 47.0, 9.0, null, ''),
      ]);
    });

    test('reads lines and the outer edge of areas as routes', () {
      final read = _read(kml);
      expect(read.routes.map((r) => (r.name, r.points.length)), [
        ('Trail', 3),
        ('Lake', 4),
        ('Both', 2),
      ]);
      expect(read.routes[0].points, [
        PlacePoint(46, 8, elevation: 500),
        PlacePoint(46.1, 8.1),
        PlacePoint(46.2, 8.2),
      ]);
      expect(read.skipped, 2);
    });

    test('reads a bare Placemark with no kml element around it', () {
      final read = _read(
        '<Placemark><name>Alone</name>'
        '<Point><coordinates>1,2</coordinates></Point></Placemark>',
      );
      expect(read.waypoints.map(_w), [('Alone', 2.0, 1.0, null, '')]);
    });
  });

  group('GeoJSON', () {
    test('reads every kind of shape', () {
      final read = _read(
        jsonEncode({
          'type': 'FeatureCollection',
          'features': [
            {
              'type': 'Feature',
              'properties': {'name': 'Camp', 'description': 'Flat'},
              'geometry': {
                'type': 'Point',
                'coordinates': [8.25, 46.5, 1820],
              },
            },
            {
              'type': 'Feature',
              'properties': {'title': 'Pair', 'desc': 'Two of them'},
              'geometry': {
                'type': 'MultiPoint',
                'coordinates': [
                  [1, 2],
                  [3, 4],
                  [300, 4],
                ],
              },
            },
            {
              'type': 'Feature',
              'properties': {'name': 'Line'},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  [8, 46],
                  [8.1, 46.1, 600],
                  ['x', 1],
                ],
              },
            },
            {
              'type': 'Feature',
              'properties': {'name': 'Lines'},
              'geometry': {
                'type': 'MultiLineString',
                'coordinates': [
                  [
                    [1, 1],
                    [2, 2],
                  ],
                  [
                    [3, 3],
                    [4, 4],
                    [5, 5],
                  ],
                  [
                    [6, 6],
                  ],
                ],
              },
            },
            {
              'type': 'Feature',
              'properties': {'name': 'Area'},
              'geometry': {
                'type': 'Polygon',
                'coordinates': [
                  [
                    [0, 0],
                    [1, 0],
                    [1, 1],
                    [0, 0],
                  ],
                  [
                    [0.1, 0.1],
                    [0.2, 0.1],
                    [0.2, 0.2],
                    [0.1, 0.1],
                  ],
                ],
              },
            },
            {
              'type': 'Feature',
              'properties': null,
              'geometry': {
                'type': 'MultiPolygon',
                'coordinates': [
                  [
                    [
                      [10, 10],
                      [11, 10],
                      [10, 10],
                    ],
                  ],
                  [
                    [
                      [20, 20],
                      [21, 20],
                      [20, 20],
                    ],
                  ],
                ],
              },
            },
            {
              'type': 'Feature',
              'properties': {'name': 'Mixed'},
              'geometry': {
                'type': 'GeometryCollection',
                'geometries': [
                  {
                    'type': 'Point',
                    'coordinates': [5, 6],
                  },
                  {
                    'type': 'LineString',
                    'coordinates': [
                      [5, 6],
                      [7, 8],
                    ],
                  },
                ],
              },
            },
            {'type': 'Feature', 'properties': {}, 'geometry': null},
            'nonsense',
          ],
        }),
      );
      expect(read.format, PlacesFormat.geoJson);
      expect(read.waypoints.map(_w), [
        ('Camp', 46.5, 8.25, 1820.0, 'Flat'),
        ('Pair', 2.0, 1.0, null, 'Two of them'),
        ('Pair', 4.0, 3.0, null, 'Two of them'),
        ('Mixed', 6.0, 5.0, null, ''),
      ]);
      expect(read.routes.map((r) => (r.name, r.points.length)), [
        ('Line', 2),
        ('Lines', 2),
        ('Lines', 3),
        ('Area', 4),
        ('', 3),
        ('', 3),
        ('Mixed', 2),
      ]);
      expect(
        read.routes.first.points.last,
        PlacePoint(46.1, 8.1, elevation: 600),
      );
      // The point at longitude 300 and the line with one point.
      expect(read.skipped, 2);
    });

    test('reads a single shape with nothing around it', () {
      final read = _read('{"type":"Point","coordinates":[2.5,1.5]}');
      expect(read.waypoints.map(_w), [('', 1.5, 2.5, null, '')]);
    });
  });

  group('what kind of file it is', () {
    test('comes from what is in it, with a byte order mark or not', () {
      expect(
        _read('\uFEFF  \n<gpx><wpt lat="1" lon="2"/></gpx>').format,
        PlacesFormat.gpx,
      );
      expect(
        _read(
          '<?xml version="1.0"?><!-- hello --><kml><Placemark><Point>'
          '<coordinates>1,2</coordinates></Point></Placemark></kml>',
        ).format,
        PlacesFormat.kml,
      );
      expect(
        _read('\n {"type":"Point","coordinates":[1,2]}').format,
        PlacesFormat.geoJson,
      );
    });

    test('anything else is turned down with the reason', () {
      expect(_problem(''), PlacesReadProblem.unknownFormat);
      expect(_problem('   \n'), PlacesReadProblem.unknownFormat);
      expect(_problem('Just some words'), PlacesReadProblem.unknownFormat);
      expect(_problem('<html><body/></html>'), PlacesReadProblem.unknownFormat);
      expect(_problem('{"format":"other"}'), PlacesReadProblem.unknownFormat);
      expect(_problem('[1,2,3]'), PlacesReadProblem.unknownFormat);
      expect(_problem('{"type":"Point",'), PlacesReadProblem.broken);
      expect(_problem('<gpx></gpx>'), PlacesReadProblem.nothingFound);
      expect(_problem('<kml/>'), PlacesReadProblem.nothingFound);
      expect(
        _problem('{"type":"FeatureCollection","features":[]}'),
        PlacesReadProblem.nothingFound,
      );
      // Only things that could not be used.
      expect(
        _problem('<gpx><wpt lat="x" lon="y"/></gpx>'),
        PlacesReadProblem.broken,
      );
    });

    test('more than 5 MB is refused, as text or as a file', () {
      expect(
        _problem('<gpx>${' ' * maxPlacesInput}</gpx>'),
        PlacesReadProblem.tooBig,
      );
      final result = readPlacesBytes(Uint8List(maxPlacesInput + 1));
      expect((result as PlacesReadFailed).problem, PlacesReadProblem.tooBig);
    });

    test('a file with bytes that are not text still gets an answer', () {
      final bytes = Uint8List.fromList([
        ...utf8.encode('<gpx><wpt lat="1" lon="2"><name>A'),
        0xFF,
        0xFE,
        ...utf8.encode('</name></wpt></gpx>'),
      ]);
      final read = readPlacesBytes(bytes) as PlacesRead;
      expect(read.waypoints.single.name, startsWith('A'));
    });
  });

  group('long lines', () {
    test('are thinned evenly to 200 points, keeping both ends', () {
      final coordinates = [
        for (var i = 0; i < 1001; i++) [i / 1000, 10 + i / 1000],
      ];
      final read = _read(
        jsonEncode({'type': 'LineString', 'coordinates': coordinates}),
      );
      final points = read.routes.single.points;
      expect(points.length, maxRoutePoints);
      expect(points.first, PlacePoint(10, 0));
      expect(points.last, PlacePoint(11, 1));
      // Evenly: every gap is 5 or 6 of the original steps.
      for (var i = 1; i < points.length; i++) {
        final gap = ((points[i].longitude - points[i - 1].longitude) * 1000)
            .round();
        expect(gap, inInclusiveRange(5, 6));
      }
    });

    test('thinEvenly leaves short lists alone', () {
      expect(thinEvenly([1, 2, 3], 200), [1, 2, 3]);
      expect(thinEvenly([1, 2, 3, 4, 5], 2), [1, 5]);
      expect(thinEvenly([1, 2, 3, 4, 5], 3), [1, 3, 5]);
    });
  });

  group('writing', () {
    final waypoints = [
      Waypoint(
        name: 'Hut & <spring> "A" it\'s',
        latitude: 46.123456,
        longitude: -8.000001,
        elevation: 1820.4,
        note: 'Line one\nLine two ]]> &amp; 😀',
      ),
      Waypoint(name: 'Plain', latitude: -0.0000004, longitude: 180),
      Waypoint(name: 'Южный лагерь', latitude: -89.5, longitude: -179.25),
    ];
    final routes = [
      PlaceRoute(
        name: 'Ridge <walk> & back',
        points: [
          PlacePoint(46, 8, elevation: 500),
          PlacePoint(46.1, 8.1),
          PlacePoint(46.2, 8.2, elevation: -12.5),
        ],
      ),
      PlaceRoute(name: 'Two', points: [PlacePoint(1, 2), PlacePoint(3, 4)]),
    ];

    for (final format in PlacesFormat.values) {
      test('${format.name}: export then import gives the same items', () {
        final text = writePlaces(format, waypoints: waypoints, routes: routes);
        final read = _read(text);
        expect(read.format, format);
        expect(read.skipped, 0);
        expect(read.waypoints.map(_w), waypoints.map(_w));
        expect(read.routes.map((r) => r.name), routes.map((r) => r.name));
        expect(read.routes.map((r) => r.points), routes.map((r) => r.points));
      });

      test('${format.name}: one item on its own reads back', () {
        final one = _read(writePlaces(format, waypoints: [waypoints.first]));
        expect(one.waypoints.map(_w), [_w(waypoints.first)]);
        expect(one.routes, isEmpty);
        final line = _read(writePlaces(format, routes: [routes.first]));
        expect(line.waypoints, isEmpty);
        expect(line.routes.single.points, routes.first.points);
      });
    }

    test('GPX is version 1.1 with waypoints before routes', () {
      final text = writePlaces(
        PlacesFormat.gpx,
        waypoints: waypoints,
        routes: routes,
      );
      expect(text, startsWith('<?xml version="1.0" encoding="UTF-8"?>'));
      expect(text, contains('<gpx version="1.1"'));
      expect(text, contains('xmlns="http://www.topografix.com/GPX/1/1"'));
      expect(text.indexOf('<wpt'), lessThan(text.indexOf('<rte>')));
      expect(
        text,
        contains(
          '<name>Hut &amp; &lt;spring&gt; &quot;A&quot; it&apos;s</name>',
        ),
      );
      // Never 1e-7 style numbers.
      expect(text, isNot(contains('e-')));
      expect(text, contains('<wpt lat="0" lon="180">'));
    });

    test('KML puts longitude first', () {
      final text = writePlaces(PlacesFormat.kml, waypoints: [waypoints.first]);
      expect(text, contains('<kml xmlns="http://www.opengis.net/kml/2.2">'));
      expect(
        text,
        contains('<coordinates>-8.000001,46.123456,1820.4</coordinates>'),
      );
    });

    test('GeoJSON is a FeatureCollection with longitude first', () {
      final json = jsonDecode(
        writePlaces(PlacesFormat.geoJson, waypoints: waypoints),
      ) as Map<String, Object?>;
      expect(json['type'], 'FeatureCollection');
      final first = (json['features']! as List).first as Map;
      expect((first['geometry'] as Map)['coordinates'], [
        -8.000001,
        46.123456,
        1820.4,
      ]);
      expect((first['properties'] as Map)['name'], waypoints.first.name);
    });

    test('file names are safe everywhere', () {
      expect(
        placesFileName('Ridge walk / 2', PlacesFormat.gpx),
        'Ridge-walk-2.gpx',
      );
      expect(placesFileName('Южный', PlacesFormat.kml), 'places.kml');
      expect(placesFileName('a', PlacesFormat.geoJson), 'a.geojson');
    });
  });

  test('random and mangled input never throws', () {
    final random = Random(11);
    final seeds = [
      writePlaces(
        PlacesFormat.gpx,
        waypoints: [Waypoint(name: 'A & B', latitude: 1, longitude: 2)],
        routes: [
          PlaceRoute(name: 'R', points: [PlacePoint(1, 2), PlacePoint(3, 4)]),
        ],
      ),
      writePlaces(
        PlacesFormat.kml,
        waypoints: [Waypoint(name: 'A', latitude: 1, longitude: 2, note: 'n')],
        routes: [
          PlaceRoute(name: 'R', points: [PlacePoint(1, 2), PlacePoint(3, 4)]),
        ],
      ),
      writePlaces(
        PlacesFormat.geoJson,
        waypoints: [Waypoint(name: 'A', latitude: 1, longitude: 2)],
        routes: [
          PlaceRoute(name: 'R', points: [PlacePoint(1, 2), PlacePoint(3, 4)]),
        ],
      ),
    ];
    const junk = [
      '<',
      '>',
      '"',
      '{',
      '}',
      '[',
      ']',
      ',',
      '&',
      '\u0000',
      '9e999',
      '-',
      'null',
      '😀',
    ];
    for (var round = 0; round < 3000; round++) {
      var text = seeds[round % seeds.length];
      for (var edits = random.nextInt(6) + 1; edits > 0; edits--) {
        final at = random.nextInt(text.length);
        switch (random.nextInt(3)) {
          case 0:
            text = text.substring(0, at);
          case 1:
            text =
                text.substring(0, at) +
                junk[random.nextInt(junk.length)] +
                text.substring(at);
          default:
            final end = min(text.length, at + random.nextInt(20));
            text = text.substring(0, at) + text.substring(end);
        }
        if (text.isEmpty) break;
      }
      final result = readPlaces(text);
      if (result is PlacesRead) {
        for (final w in result.waypoints) {
          expect(validCoordinates(w.latitude, w.longitude), isTrue);
        }
        for (final r in result.routes) {
          expect(r.points.length, inInclusiveRange(2, maxRoutePoints));
        }
      }
    }
  });

  test('shapes nested absurdly deep are turned down, not a crash', () {
    var nested = '{"type":"Point","coordinates":[1,2]}';
    for (var i = 0; i < 5000; i++) {
      nested = '{"type":"GeometryCollection","geometries":[$nested]}';
    }
    expect(readPlaces(nested), isA<PlacesReadFailed>());
    const depth = 100000;
    expect(
      readPlaces(
        '<gpx>${'<a>' * depth}<wpt lat="1" lon="2"/>${'</a>' * depth}</gpx>',
      ),
      isA<PlacesRead>(),
    );
  });

  group('hostile files of about 1 MB are answered quickly', () {
    void quick(String name, String text, void Function(PlacesReadResult) then) {
      test(name, () {
        expect(text.length, inInclusiveRange(900000, 1300000));
        final clock = Stopwatch()..start();
        final result = readPlaces(text);
        expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
        then(result);
      });
    }

    quick(
      'KML coordinates with a long run of white space',
      '<kml><Placemark><name>Gap</name><LineString><coordinates>'
          '8,46${' ' * 500000}\n${'\t' * 500000}8.1 , 46.1'
          '</coordinates></LineString></Placemark></kml>',
      (result) {
        final route = (result as PlacesRead).routes.single;
        expect(route.points, [PlacePoint(46, 8), PlacePoint(46.1, 8.1)]);
      },
    );

    quick(
      'end tags that match nothing',
      '<gpx>${'<a>' * 160000}<wpt lat="1" lon="2"/>${'</b>' * 130000}</gpx>',
      (result) => expect((result as PlacesRead).waypoints, hasLength(1)),
    );

    quick(
      'placemarks inside placemarks',
      '<kml>${'<Placemark>' * 90000}'
          '<Point><coordinates>8,46</coordinates></Point>'
          '${'</Placemark>' * 2}</kml>',
      // Placemarks inside a placemark aren't gone into, so nothing is found.
      (result) => expect(
        (result as PlacesReadFailed).problem,
        PlacesReadProblem.nothingFound,
      ),
    );
  });

  test('a shape in a nested placemark is not read again for each one', () {
    final result = readPlaces(
      '<kml><Placemark><name>Outer</name>'
      '<Point><coordinates>8,46</coordinates></Point>'
      '<Placemark><name>Inner</name>'
      '<Point><coordinates>9,47</coordinates></Point>'
      '</Placemark></Placemark>'
      '<Placemark><name>Next</name>'
      '<Point><coordinates>10 , 48 , 5</coordinates></Point>'
      '</Placemark></kml>',
    ) as PlacesRead;
    expect(
      [for (final w in result.waypoints) '${w.name} ${w.latitude}'],
      ['Outer 46.0', 'Next 48.0'],
    );
    expect(result.waypoints.last.elevation, 5);
  });

  test('a file with too many elements is turned down as too big', () {
    final result = readPlaces('<gpx>${'<a/>' * (xmlMaxNodes + 1)}</gpx>');
    expect((result as PlacesReadFailed).problem, PlacesReadProblem.tooBig);
  });

  test('only so many waypoints and routes are taken from one file', () {
    final points = [
      for (var i = 0; i < maxPlacesReadWaypoints + 40; i++)
        '[${(i % 300) / 10},${i ~/ 300}]',
    ].join(',');
    final lines = [
      for (var i = 0; i < maxPlacesReadRoutes + 7; i++)
        '[[0,${i / 100}],[1,${i / 100}]]',
    ].join(',');
    final result = readPlaces(
      '{"type":"GeometryCollection","geometries":['
      '{"type":"MultiPoint","coordinates":[$points]},'
      '{"type":"MultiLineString","coordinates":[$lines]}]}',
    ) as PlacesRead;
    expect(result.waypoints, hasLength(maxPlacesReadWaypoints));
    expect(result.routes, hasLength(maxPlacesReadRoutes));
    expect(result.skipped, 47);
  });

  test(
    'a long file is read on another isolate, with the same answer',
    () async {
      final text =
          '<gpx>${'<wpt lat="1" lon="2"><name>Far</name></wpt>'}'
          '${' ' * 200000}</gpx>';
      final here = readPlaces(text) as PlacesRead;
      final away = await readPlacesAway(text) as PlacesRead;
      expect(away.waypoints.single.name, here.waypoints.single.name);
      expect(away.waypoints.single.point, here.waypoints.single.point);
      final bytes = await readPlacesBytesAway(
        Uint8List.fromList(utf8.encode(text)),
      );
      expect((bytes as PlacesRead).waypoints, hasLength(1));
    },
  );
}
