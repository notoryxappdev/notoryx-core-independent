// Downloading a map area: the key, the estimate, stopping, and the list.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/map_cache.dart';
import 'package:notoryx_core/app/map_download.dart';
import 'package:notoryx_core/app/map_packs.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/screens/map_download_screen.dart';
import 'package:notoryx_core/screens/map_look.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;

import '../app/map_download_test.dart' show FakeMapKey, tile;
import '../support/connected_app.dart';

void main() {
  late Directory dir;
  late FakeMapKey key;
  late Future<http.Response> Function() server;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('areas');
    key = FakeMapKey(null);
    server = () async => http.Response.bytes(tile(1), 200);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    home: (_) => const MapDownloadScreen(),
    locale: locale,
    textScale: textScale,
    overrides: [
      mapTilesProvider.overrideWithValue(null),
      mapAreaDirProvider.overrideWith((ref) async => dir),
      mapKeyStoreProvider.overrideWithValue(key),
      mapAreaPauseProvider.overrideWithValue((_) async {}),
      mapAreaClientProvider.overrideWithValue(
        () => MockClient((_) => server()),
      ),
      allowedPhonePositionProvider.overrideWithValue(
        () async => const LatLng(46.55, 8.35),
      ),
    ],
  );

  FilledButton button(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('map-download')));

  Finder list() => find.byType(Scrollable).last;

  Future<void> addKey(ConnectedApp app, WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('map-key-edit')),
      100,
      scrollable: list(),
    );
    await app.tap(find.byKey(const ValueKey('map-key-edit')));
    await tester.enterText(find.byKey(const ValueKey('map-key-field')), 'no');
    await app.tap(find.byKey(const ValueKey('map-key-save')));
    expect(find.text('That doesn’t look like a key.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('map-key-field')),
      ' test-key-0000 ',
    );
    await app.tap(find.byKey(const ValueKey('map-key-save')));
  }

  Future<void> download(ConnectedApp app, WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('map-download')),
      -100,
      scrollable: list(),
    );
    await app.tap(find.byKey(const ValueKey('map-download')));
    expect(
      find.textContaining('Each tile counts towards your Stadia Maps plan.'),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const ValueKey('area-name')), 'Ridge');
    await tester.pump();
    await app.tap(find.byKey(const ValueKey('area-name-ok')));
    await app.settle(20);
  }

  testWidgets('a key first, then an area, then deleting it', (tester) async {
    final app = await open(tester);
    expect(find.textContaining('Tiles: '), findsOneWidget);
    expect(button(tester).onPressed, isNull);
    await addKey(app, tester);
    expect(key.key, 'test-key-0000');
    expect(find.text('A key is saved on this phone.'), findsOneWidget);
    expect(find.textContaining('couldn’t keep the key'), findsNothing);
    await tester.scrollUntilVisible(
      find.textContaining('OpenStreetMap map servers don’t allow'),
      100,
      scrollable: list(),
    );

    await download(app, tester);
    expect(find.text('Ridge is ready to use with no signal.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byIcon(Icons.delete_outline),
      100,
      scrollable: list(),
    );
    await tester.pump();
    expect(find.text('Get the missing tiles'), findsNothing);
    await app.tap(find.byIcon(Icons.delete_outline));
    expect(find.text('Delete Ridge?'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('area-delete-ok')));
    expect(dir.listSync(), isEmpty);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
    await app.close();
  });

  testWidgets('a key the phone can’t keep safely isn’t used', (tester) async {
    key.works = false;
    final app = await open(tester);
    await addKey(app, tester);
    expect(find.textContaining('couldn’t keep the key'), findsOneWidget);
    expect(find.text('No key yet. Add one to download.'), findsOneWidget);
    await app.close();
  });

  testWidgets('stopping keeps the tiles, and the rest can be fetched', (
    tester,
  ) async {
    key.key = 'test-key-0000';
    final app = await open(tester);
    var asked = 0;
    final hold = Completer<http.Response>();
    server = () async =>
        ++asked > 6 ? await hold.future : http.Response.bytes(tile(1), 200);
    await download(app, tester);
    expect(find.textContaining('Ridge: 6 of'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('map-download-stop')));
    expect(find.text('Stopped. What was downloaded is kept.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await app.settle();

    server = () async => http.Response.bytes(tile(1), 200);
    await tester.scrollUntilVisible(
      find.text('Get the missing tiles'),
      100,
      scrollable: list(),
    );
    await app.tap(find.text('Get the missing tiles'));
    await app.settle(20);
    expect(find.text('Get the missing tiles'), findsNothing);
    expect(find.text('Ridge is ready to use with no signal.'), findsOneWidget);
    await app.close();
  });

  testWidgets('a damaged file can only be deleted', (tester) async {
    File('${dir.path}/half.mbtiles').writeAsStringSync('nope');
    final app = await open(tester);
    await tester.scrollUntilVisible(
      find.text('Damaged map'),
      100,
      scrollable: list(),
    );
    await tester.pump();
    await app.tap(find.byTooltip('Delete Damaged map?'));
    await app.tap(find.byKey(const ValueKey('area-delete-ok')));
    expect(dir.listSync(), isEmpty);
    // The list is read from the disk again, which a busy computer takes
    // its time over.
    for (
      var i = 0;
      i < 20 && find.text('Damaged map').evaluate().isNotEmpty;
      i++
    ) {
      await app.settle();
    }
    expect(find.text('Damaged map'), findsNothing);
    await app.close();
  });

  testWidgets('a download that ends under the cover says nothing', (
    tester,
  ) async {
    key.key = 'test-key-0000';
    final app = await open(tester);
    final hold = Completer<http.Response>();
    server = () => hold.future;
    await download(app, tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MapDownloadScreen)),
    )..read(coverModeProvider.notifier).raise();
    hold.complete(http.Response.bytes(tile(1), 200));
    server = () async => http.Response.bytes(tile(1), 200);
    await app.settle(20);
    expect(container.read(mapDownloadProvider), isNull);
    expect(find.byType(SnackBar), findsNothing);
    await app.close();
  });

  testWidgets('too many tiles can’t be downloaded', (tester) async {
    key.key = 'test-key-0000';
    final app = await open(tester);
    tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .move(const LatLng(46.55, 8.35), 6);
    await app.settle();
    expect(find.textContaining('Too many tiles'), findsOneWidget);
    expect(button(tester).onPressed, isNull);
    await app.close();
  });

  testWidgets('it fits a small screen with large German text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await open(tester, locale: const Locale('de'), textScale: 2);
    await tester.drag(list(), const Offset(0, -900));
    await app.settle();
    expect(tester.takeException(), isNull);
    await app.close();
  });

  testWidgets('every map draws downloaded areas, with their credit', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        mapCacheProvider.overrideWith(
          (ref) async => const DisabledMapCachingProvider(),
        ),
        activeMapPackPathProvider.overrideWith((ref) async => null),
        mapAreaPathsProvider.overrideWith((ref) async => ['/a', '/b']),
      ],
    );
    addTearDown(container.dispose);
    container.listen(mapTilesProvider, (_, _) {});
    await container.read(mapCacheProvider.future);
    await container.read(activeMapPackPathProvider.future);
    await container.read(mapAreaPathsProvider.future);
    await tester.pump(const Duration(milliseconds: 1));
    final tiles = container.read(mapTilesProvider)! as DownloadedMapTiles;
    final layer = (tiles.tiles as MapLook).tiles as TileLayer;
    final first = layer.tileProvider as MapPackTileProvider;
    final second = first.fallback as MapPackTileProvider;
    expect(second.fallback, isA<NetworkTileProvider>());
    await tester.pumpWidget(
      const MaterialApp(home: DownloadedMapTiles(tiles: SizedBox())),
    );
    expect(find.textContaining('Stadia Maps'), findsOneWidget);
  });
}
