import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/elevation.dart';

import '../support/fake_elevation.dart';

void main() {
  List<LatLng> points(int count) => [
    for (var i = 0; i < count; i++) LatLng(i / 100, 0),
  ];

  late List<int> asked;
  late List<Duration> waits;
  late DateTime now;

  setUp(() {
    asked = [];
    waits = [];
    now = DateTime.utc(2026, 12, 31);
  });

  ElevationClient client(ElevationFetch fetch) => ElevationClient(
    fetch: (points, stop) {
      asked.add(points.length);
      return fetch(points, stop);
    },
    wait: (time) async => waits.add(time),
    clock: () => now,
  );

  test('asks a hundred at a time and keeps the order', () async {
    final progress = <double>[];
    final heights = await client(groundLike((p) => p.latitude * 100))
        .heights(points(250), onProgress: progress.add);
    expect(asked, [100, 100, 50]);
    expect(heights, hasLength(250));
    expect(heights[0], 0);
    expect(heights[249], closeTo(249, 1e-6));
    expect(progress, [0, 0.4, 0.8, 1]);
  });

  test('remembers heights for a day', () async {
    final c = client(flatGround);
    await c.heights(points(3));
    now = now.add(const Duration(hours: 23));
    await c.heights(points(4));
    expect(asked, [3, 1]);
    now = now.add(const Duration(hours: 2));
    await c.heights(points(3));
    expect(asked, [3, 1, 3]);
  });

  test('doesn’t remember that a height is missing', () async {
    final c = client(groundLike((p) => p.latitude > 0 ? null : 5));
    expect(await c.heights(points(2)), [5, null]);
    await c.heights(points(2));
    expect(asked, [2, 1]);
  });

  test('tries four times, waiting twice as long each time', () async {
    await expectLater(
      client(noInternet).heights(points(1)),
      throwsA(ElevationProblem.offline),
    );
    expect(asked, hasLength(4));
    expect(waits, const [
      Duration(milliseconds: 300),
      Duration(milliseconds: 600),
      Duration(milliseconds: 1200),
    ]);
  });

  test('a busy service is tried again, a refusal isn’t', () async {
    var tries = 0;
    final heights = await client(
      (points, _) async => ++tries < 3
          ? (status: tries == 1 ? 429 : 503, body: '')
          : heightsReply([7]),
    ).heights(points(1));
    expect(heights, [7]);
    await expectLater(
      client((_, _) async => (status: 429, body: '')).heights(points(1)),
      throwsA(ElevationProblem.busy),
    );
    asked.clear();
    await expectLater(
      client((_, _) async => (status: 400, body: '')).heights(points(1)),
      throwsA(ElevationProblem.badReply),
    );
    expect(asked, hasLength(1));
  });

  test('trying again only asks for what’s missing', () async {
    var online = false;
    final c = client((points, stop) {
      if (asked.length > 1 && !online) return noInternet(points, stop);
      return flatGround(points, stop);
    });
    await expectLater(
      c.heights(points(150)),
      throwsA(ElevationProblem.offline),
    );
    asked.clear();
    online = true;
    expect(await c.heights(points(150)), hasLength(150));
    expect(asked, [50]);
  });

  test('stops at once when told to, even while waiting', () async {
    final stop = ElevationCancel();
    final work = client((_, _) => Completer<ElevationReply>().future)
        .heights(points(1), stop: stop);
    stop.cancel();
    await expectLater(work, throwsA(ElevationProblem.cancelled));
  });

  test('won’t ask for more points than the limit', () async {
    await expectLater(
      client(flatGround).heights(points(elevationMaxPoints + 1)),
      throwsA(ElevationProblem.tooMany),
    );
    expect(asked, isEmpty);
  });

  test('parseElevations accepts only a matching list of heights', () {
    expect(parseElevations('{"elevation":[1,2.5]}', 2), [1.0, 2.5]);
    expect(parseElevations('{"elevation":[nan,null,-32768]}', 3), [
      null,
      null,
      null,
    ]);
    expect(parseElevations('{"elevation":[1]}', 2), isNull);
    expect(parseElevations('{"elevation":["x",2]}', 2), isNull);
    expect(parseElevations('nope', 1), isNull);
    expect(parseElevations('[1]', 1), isNull);
  });

  test('the question names each point once, to about a metre', () {
    final uri = elevationUri(const [LatLng(1, 2), LatLng(-3.1234567, 4)]);
    expect(uri.host, 'api.open-meteo.com');
    expect(uri.queryParameters, {
      'latitude': '1.00000,-3.12346',
      'longitude': '2.00000,4.00000',
    });
  });
}
