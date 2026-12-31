// The trails screen: downloading, planning a walk by tapping or by name,
// saving it, and deleting an area.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/distance_text.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/range_rings.dart';
import 'package:notoryx_core/app/trail_store.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/trails_screen.dart';

import '../support/connected_app.dart';
import '../support/trail_reply.dart';

/// Runs heavy work where the test is, so nothing waits for another isolate.
Future<T> _here<T>(T Function() work) async => work();

void main() {
  late Directory dir;
  late Future<http.StreamedResponse> Function() server;
  LatLng? phone;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('trails');
    phone = const LatLng(46.55, 8.35);
    final Uint8List reply = trailReply([
      way(1, [(46.55, 8.2), (46.55, 8.5)]),
      node(2, 46.551, 8.34, {'natural': 'peak', 'name': 'Pointy Peak'}),
    ]);
    server = () async => http.StreamedResponse(Stream.value(reply), 200);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    DistanceUnit unit = DistanceUnit.metric,
  }) => ConnectedApp.open(
    tester,
    home: (_) => const TrailsScreen(),
    locale: locale,
    textScale: textScale,
    prepare: (radio) => radio
      ..latitude = 46.7
      ..longitude = 8.7,
    overrides: [
      mapTilesProvider.overrideWithValue(null),
      distanceUnitProvider.overrideWithValue(unit),
      trailDirProvider.overrideWith((ref) async => dir),
      trailWorkerProvider.overrideWithValue(_here),
      trailClientProvider.overrideWithValue(
        () => MockClient.streaming((_, _) => server()),
      ),
      allowedPhonePositionProvider.overrideWithValue(() async => phone),
      phonePositionProvider.overrideWithValue(() async => phone),
    ],
  );

  MapCamera camera(WidgetTester tester) =>
      tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera;

  Future<void> download(ConnectedApp app, WidgetTester tester) async {
    await app.tap(find.byKey(const ValueKey('trail-download')));
    await tester.enterText(find.byKey(const ValueKey('area-name')), ' Ridge ');
    await tester.pump();
    await app.tap(find.byKey(const ValueKey('area-name-ok')));
    await app.settle(20);
  }

  /// Taps the map [east] pixels right of its middle and [south] below it.
  Future<void> tapMap(
    ConnectedApp app,
    WidgetTester tester,
    double east, [
    double south = 0,
  ]) async {
    await tester.tapAt(
      tester.getCenter(find.byType(FlutterMap)) + Offset(east, south),
    );
    await app.settle(10);
  }

  testWidgets('a download that ends under the cover says nothing', (
    tester,
  ) async {
    final app = await open(tester);
    final reply = await server();
    final hold = Completer<http.StreamedResponse>();
    server = () => hold.future;
    await download(app, tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrailsScreen)),
    )..read(coverModeProvider.notifier).raise();
    hold.complete(reply);
    await app.settle(20);
    expect(container.read(trailDownloadProvider), isNull);
    expect(
      await app.run(() => container.read(trailAreasProvider.future)),
      isA<List<TrailArea>>(),
    );
    expect(find.byType(SnackBar), findsNothing);
    await app.close();
  });

  testWidgets('it opens where the phone is, else where the radio is', (
    tester,
  ) async {
    var app = await open(tester);
    expect(camera(tester).center.latitude, closeTo(46.55, 0.001));
    await app.close();

    phone = null;
    app = await open(tester);
    expect(camera(tester).center.latitude, closeTo(46.7, 0.001));
    await app.tap(find.byKey(const ValueKey('map-go-to-me')));
    expect(
      find.text('Location is off or not allowed for NOTORYX Independent.'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('download, plan a walk, save it, start again', (tester) async {
    final app = await open(tester);
    expect(find.textContaining('No trails on this phone yet'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('trail-download')));
    expect(find.textContaining('gets sent to overpass-api.de'), findsOneWidget);
    // A name is needed.
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('area-name-ok')))
          .onPressed,
      isNull,
    );
    await app.tap(find.text('Cancel'));
    await download(app, tester);
    expect(
      find.text('The trails for Ridge are on this phone.'),
      findsOneWidget,
    );
    expect(find.text('Tap the map where you want to start.'), findsOneWidget);

    await tapMap(app, tester, -150, 15);
    expect(find.text('Now tap where you want to finish.'), findsOneWidget);
    await tapMap(app, tester, 150);
    expect(find.textContaining('km in all'), findsOneWidget);
    expect(find.textContaining('km on trails'), findsOneWidget);
    expect(
      find.textContaining('from the start to the nearest trail'),
      findsOneWidget,
    );
    expect(find.textContaining('on foot'), findsOneWidget);
    expect(
      find.textContaining('Hills, difficulty, weather and breaks'),
      findsOneWidget,
    );
    expect(find.textContaining('Map data can be wrong'), findsOneWidget);

    await app.tap(find.byKey(const ValueKey('trail-save')));
    await app.tap(find.byKey(const ValueKey('area-name-ok')));
    expect(find.text('Saved as a route.'), findsOneWidget);
    final kept = await app.run(() => PlacesEditor(app.store).all());
    final route = kept.routes.single;
    expect(route.name, 'Walking route');
    // From the tap, down to the trail, and along it.
    expect(route.points, hasLength(3));
    expect(route.points[1].latitude, closeTo(46.55, 0.0001));

    // A third tap is a new start.
    await tapMap(app, tester, 40);
    expect(find.text('Now tap where you want to finish.'), findsOneWidget);
    expect(find.textContaining('in all'), findsNothing);
    await app.tap(find.byKey(const ValueKey('trail-clear')));
    expect(find.text('Tap the map where you want to start.'), findsOneWidget);
    await app.close();
  });

  testWidgets('no trail near enough is said, in the units used here', (
    tester,
  ) async {
    final app = await open(tester, unit: DistanceUnit.imperial);
    await download(app, tester);
    await tapMap(app, tester, 0, -80);
    await tapMap(app, tester, 100);
    expect(
      find.text('There’s no trail within 0.3 mi of the start.'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('a place found by name can be the start', (tester) async {
    final app = await open(tester);
    await download(app, tester);
    await app.tap(find.byKey(const ValueKey('trail-search')));
    await tester.enterText(
      find.byKey(const ValueKey('trail-search-field')),
      'nowhere',
    );
    await app.settle();
    expect(find.textContaining('Nothing found'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('trail-search-field')),
      'POINTY',
    );
    await app.settle();
    expect(find.text('Peak'), findsOneWidget);
    await app.tap(find.text('Pointy Peak'));
    expect(find.byKey(const ValueKey('trail-end-here')), findsNothing);
    await app.tap(find.byKey(const ValueKey('trail-start-here')));
    expect(find.text('Now tap where you want to finish.'), findsOneWidget);
    expect(camera(tester).center.latitude, closeTo(46.551, 0.0001));
    await app.close();
  });

  testWidgets('deleting an area asks first', (tester) async {
    final app = await open(tester);
    await download(app, tester);
    await app.tap(find.byKey(const ValueKey('trail-areas')));
    expect(find.textContaining('named places: 1'), findsOneWidget);
    final delete = find.byIcon(Icons.delete_outline);
    await app.tap(delete);
    expect(find.text('Delete Ridge?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(delete, findsOneWidget);
    await app.tap(delete);
    await app.tap(find.byKey(const ValueKey('area-delete-ok')));
    expect(find.text('Nothing downloaded yet.'), findsOneWidget);
    expect(dir.listSync(), isEmpty);
    await app.close();
  });

  testWidgets('a download can be stopped, and a failure is explained', (
    tester,
  ) async {
    final app = await open(tester);
    final never = Completer<http.StreamedResponse>();
    server = () => never.future;
    await download(app, tester);
    expect(find.textContaining('Downloading Ridge'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('trail-stop')));
    expect(find.text('Download stopped. Nothing was saved.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await app.settle();
    server = () async => http.StreamedResponse(const Stream.empty(), 429);
    await download(app, tester);
    expect(find.textContaining('The map data service is busy'), findsOneWidget);
    await app.close();
  });

  testWidgets('a view of half the world can’t be downloaded', (tester) async {
    final app = await open(tester);
    tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .move(const LatLng(46.55, 8.35), 5);
    await app.settle();
    expect(
      find.textContaining('Zoom in until it’s under 2500'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('trail-download')))
          .onPressed,
      isNull,
    );
    await app.close();
  });

  testWidgets('it fits a small screen with large German text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await open(tester, locale: const Locale('de'), textScale: 2);
    await download(app, tester);
    await tapMap(app, tester, -60);
    await tapMap(app, tester, 60);
    expect(find.textContaining('insgesamt'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
