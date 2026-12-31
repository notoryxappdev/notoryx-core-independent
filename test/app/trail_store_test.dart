// Downloading trail areas, the list of them, and routes and places in them.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/capped_fetch.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/trail_data.dart';
import 'package:notoryx_core/app/trail_router.dart';
import 'package:notoryx_core/app/trail_store.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/trail_reply.dart';

const box = (south: 46.5, west: 8.2, north: 46.6, east: 8.4);
const nextBox = (south: 46.5, west: 8.4, north: 46.6, east: 8.6);

final reply = trailReply([
  way(1, [(46.55, 8.3), (46.55, 8.41)]),
  node(2, 46.56, 8.3, {'natural': 'peak', 'name': 'Pointy Peak'}),
]);
final nextReply = trailReply([
  way(1, [(46.55, 8.3), (46.55, 8.41)]),
  way(3, [(46.55, 8.41), (46.55, 8.5)]),
  node(4, 46.56, 8.5, {'place': 'village', 'name': 'Élan Valley'}),
]);

void main() {
  late Directory dir;
  late MeshDatabase db;
  late ProviderContainer container;
  late Future<http.StreamedResponse> Function(http.BaseRequest, String body)
  server;

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    dir = await Directory.systemTemp.createTemp('trails');
    db = MeshDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        trailDirProvider.overrideWith((ref) async => dir),
        trailClientProvider.overrideWithValue(
          () => MockClient.streaming(
            (request, body) async =>
                server(request, await body.bytesToString()),
          ),
        ),
      ],
    );
    container.listen(trailAreasProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  http.StreamedResponse answer(List<int> bytes, [int status = 200]) =>
      http.StreamedResponse(Stream.value(bytes), status);

  Future<TrailDownloadProblem?> download([
    TrailBox where = box,
    String name = 'Ridge',
  ]) => container.read(trailDownloadProvider.notifier).download(where, name);

  Future<List<TrailArea>> areas() async {
    await pumpEventQueue();
    return container.read(trailAreasProvider.future);
  }

  test('an area is asked for politely, kept, and listed', () async {
    late http.BaseRequest asked;
    late String question;
    server = (request, body) async {
      asked = request;
      question = body;
      return answer(reply);
    };
    expect(await download(), isNull);
    expect(asked.method, 'POST');
    expect('${asked.url}', 'https://overpass-api.de/api/interpreter');
    expect(asked.headers['User-Agent'], trailUserAgent);
    expect(Uri.splitQueryString(question)['data'], trailQuery(box));

    final area = (await areas()).single;
    expect(area.name, 'Ridge');
    expect(area.box, box);
    expect(area.reach.east, 8.41);
    expect(area.points, 2);
    expect(area.places, 1);
    expect(dir.listSync(), hasLength(2));
    final kept = dir.listSync().whereType<File>().fold(
      0,
      (sum, f) => sum + f.lengthSync(),
    );
    expect(area.bytes, kept);
    expect(container.read(trailDownloadProvider), isNull);
  });

  test('every way it can go wrong is told apart, and leaves nothing', () async {
    final wrong =
        <TrailDownloadProblem, Future<http.StreamedResponse> Function()>{
          TrailDownloadProblem.noConnection: () async =>
              throw const SocketException('down'),
          TrailDownloadProblem.broken: () async => answer([1, 2, 3]),
          TrailDownloadProblem.nothing: () async => answer(trailReply([])),
          TrailDownloadProblem.busy: () async => answer([], 429),
          TrailDownloadProblem.tooMuch: () async => http.StreamedResponse(
            const Stream.empty(),
            200,
            contentLength: maxTrailReply + 1,
          ),
        };
    for (final MapEntry(key: problem, value: reply) in wrong.entries) {
      server = (_, _) => reply();
      expect(await download(), problem);
    }
    server = (_, _) async => answer([], 504);
    expect(await download(), TrailDownloadProblem.busy);
    server = (_, _) async => answer([], 400);
    expect(await download(), TrailDownloadProblem.broken);
    server = (_, _) async =>
        answer(trailReply([], remark: 'runtime error: Query timed out'));
    expect(await download(), TrailDownloadProblem.busy);
    expect(await areas(), isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('a download can be stopped while it is coming in', () async {
    final body = StreamController<List<int>>();
    final started = Completer<void>();
    server = (_, _) async {
      started.complete();
      return http.StreamedResponse(body.stream, 200);
    };
    final result = download();
    await started.future;
    body.add([0x7B]);
    await pumpEventQueue();
    // A second one doesn't start meanwhile.
    expect(await download(), TrailDownloadProblem.busy);
    container.read(trailDownloadProvider.notifier).cancel();
    expect(await result, TrailDownloadProblem.cancelled);
    expect(container.read(trailDownloadProvider), isNull);
    expect(await areas(), isEmpty);
    expect(dir.listSync(), isEmpty);
    unawaited(body.close());
  });

  test('reading stops at the size and time limits', () async {
    Future<FetchProblem?> read(
      Stream<List<int>> body, {
      Duration timeout = const Duration(seconds: 30),
    }) async {
      try {
        await fetchCapped(
          MockClient.streaming(
            (_, _) async => http.StreamedResponse(body, 200),
          ),
          http.Request('GET', Uri.https('maps.test', '/')),
          maxBytes: 1000,
          timeout: timeout,
          cancel: CancelSwitch(),
        );
        return null;
      } on FetchException catch (e) {
        return e.problem;
      }
    }

    // An answer that never ends.
    final endless = Stream.periodic(Duration.zero, (_) => List.filled(300, 1));
    expect(await read(endless), FetchProblem.tooBig);
    // One that never says anything.
    final silent = StreamController<List<int>>();
    expect(
      await read(silent.stream, timeout: const Duration(milliseconds: 20)),
      FetchProblem.tooSlow,
    );
    expect(await read(Stream.value(List.filled(1000, 1))), isNull);
    expect(
      await read(Stream.error(const SocketException('gone'))),
      FetchProblem.noConnection,
    );
  });

  test('a stop button holds on to nothing that is done', () async {
    final cancel = CancelSwitch();
    for (var i = 0; i < 50; i++) {
      await fetchCapped(
        MockClient((_) async => http.Response('tile', 200)),
        http.Request('GET', Uri.https('maps.test', '/')),
        maxBytes: 1000,
        timeout: const Duration(seconds: 30),
        cancel: cancel,
      );
      await cancel.cutShort(Future.value());
    }
    expect(cancel.listeners, 0);

    final waiting = cancel.cutShort(Completer<void>().future);
    expect(cancel.listeners, 1);
    cancel.cancel();
    await waiting;
    await cancel.cutShort(Completer<void>().future);
    expect(cancel.listeners, 0);
  });

  test('a route runs across two areas, and saving keeps its ends', () async {
    server = (_, _) async => answer(reply);
    expect(await download(), isNull);
    final find = container.read(trailRouteFinderProvider);
    const start = LatLng(46.551, 8.35), end = LatLng(46.55, 8.48);
    await areas();
    expect(
      ((await find(start, end)) as NoTrailRoute).problem,
      TrailRouteProblem.endTooFar,
    );
    expect(
      ((await find(end, start)) as NoTrailRoute).problem,
      TrailRouteProblem.noArea,
    );

    // Inside the square, but nowhere near its one trail.
    expect(
      ((await find(const LatLng(46.51, 8.25), start)) as NoTrailRoute).problem,
      TrailRouteProblem.startTooFar,
    );

    server = (_, _) async => answer(nextReply);
    expect(await download(nextBox, 'Valley'), isNull);
    await areas();
    final route = await find(start, end) as TrailRoute;
    expect(route.startOffMetres, closeTo(111, 1));
    expect(route.endOffMetres, lessThan(1));
    final points = trailRoutePoints(route, start, end);
    expect(points.first, PlacePoint(start.latitude, start.longitude));
    expect(points[1], PlacePoint(46.55, 8.35));
    expect(
      PlaceRoute(name: 'Walk', points: points).metres,
      closeTo(route.metres, 1),
    );
  });

  test('a missing or damaged file is told apart from no trail', () async {
    server = (_, _) async => answer(reply);
    await download();
    final area = (await areas()).single;
    final find = container.read(trailRouteFinderProvider);
    final file = File(trailLinesPath(dir.path, area.id));
    file.writeAsBytesSync([1, 2, 3]);
    Future<TrailRouteProblem> problem() async => ((await find(
      const LatLng(46.55, 8.31),
      const LatLng(46.55, 8.4),
    )) as NoTrailRoute).problem;
    expect(await problem(), TrailRouteProblem.damaged);
    file.deleteSync();
    expect(await problem(), TrailRouteProblem.damaged);
    expect(await container.read(trailLinesProvider(area.id).future), isNull);
  });

  test('deleting removes the area and its files, and no other', () async {
    server = (_, _) async => answer(reply);
    await download();
    await download(box, 'Again');
    final [again, ridge] = await areas();
    expect(again.name, 'Again');
    await deleteTrailArea(container.read(storeProvider), dir, ridge.id);
    expect((await areas()).single.id, again.id);
    expect(dir.listSync(), hasLength(2));
  });

  test('a damaged list, or an id that is a path, is not trusted', () async {
    final store = container.read(storeProvider);
    for (final raw in [
      'x',
      '{}',
      '[1, {"id": "../../x", "name": "a", "bytes": 1, "points": 1, '
          '"places": 1, "saved": 1, "box": [1,1,2,2], "reach": [1,1,2,2]}]',
    ]) {
      await store.saveSetting('trails:areas', raw);
      expect(await areas(), isEmpty);
    }
  });

  test('nothing is listed under the cover', () async {
    server = (_, _) async => answer(reply);
    await download();
    expect(await areas(), hasLength(1));
    container.read(coverModeProvider.notifier).raise();
    expect(await areas(), isEmpty);
  });

  test('places are found without accents, best matches first', () async {
    server = (_, _) async => answer(reply);
    await download();
    server = (_, _) async => answer(nextReply);
    await download(nextBox, 'Valley');
    await areas();
    final sub = container.listen(trailPlacesProvider, (_, _) {});
    final places = await container.read(trailPlacesProvider.future);
    sub.close();
    expect(places, hasLength(2));
    List<String> names(String query, {int most = 30}) => [
      for (final f in searchTrailPlaces(
        query,
        places: places,
        waypoints: [Waypoint(name: 'Old élan camp', latitude: 1, longitude: 2)],
        most: most,
      ))
        f.name,
    ];
    expect(names('elan'), ['Élan Valley', 'Old élan camp']);
    expect(names('ELAN', most: 1), ['Élan Valley']);
    expect(names('peak'), ['Pointy Peak']);
    expect(names('  '), isEmpty);
  });

  test('areas for a route: joined ones, the useful first, not too many', () {
    TrailArea area(String id, double west, {int points = 10}) {
      final box = (south: 1.0, west: west, north: 2.0, east: west + 1);
      return TrailArea(
        id: id,
        name: id,
        box: box,
        reach: box,
        bytes: 1,
        points: points,
        places: 0,
        saved: DateTime(2027),
      );
    }

    final all = [area('9', 9), area('0', 0), area('1', 1), area('2', 2)];
    List<String> ids(({List<TrailArea> areas, bool skipped}) r) => [
      for (final a in r.areas) a.id,
    ];
    const start = LatLng(1.5, 0.5), end = LatLng(1.5, 1.5);
    final some = areasForRoute(all, start, end);
    expect(ids(some), ['0', '1', '2']);
    expect(some.skipped, isFalse);
    final few = areasForRoute(all, start, end, most: 20);
    expect(ids(few), ['0', '1']);
    expect(few.skipped, isTrue);
  });
}
