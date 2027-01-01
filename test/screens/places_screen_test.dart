// Waypoints and routes: the lists, adding by hand, import, export, sending
// to a chat, undo, the map layer, and the two ways in from other screens.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/places_io.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/track_log.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/places_layer.dart';
import 'package:notoryx_core/screens/places_screen.dart';
import 'package:notoryx_core/screens/position_map_screen.dart';
import 'package:notoryx_core/screens/track_log_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  final saved = <(String, String)>[];
  Uint8List? picked;
  LatLng? phone;

  setUp(() {
    saved.clear();
    picked = null;
    phone = const LatLng(46.5, 8.25);
  });

  List<Override> overrides() => [
    mapTilesProvider.overrideWithValue(null),
    trackFileSaverProvider.overrideWithValue((name, bytes) async {
      saved.add((name, utf8.decode(bytes)));
      return true;
    }),
    placesFilePickerProvider.overrideWithValue(() async => picked),
    phonePositionProvider.overrideWithValue(() async => phone),
  ];

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Future<void> Function(PlacesEditor editor)? kept,
    Widget Function(ConnectedApp app)? home,
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    home: home ?? (_) => const PlacesScreen(),
    locale: locale,
    textScale: textScale,
    overrides: overrides(),
    before: (app) async {
      await kept?.call(PlacesEditor(app.store));
      await before?.call(app);
    },
  );

  Future<Places> places(ConnectedApp app) =>
      app.run(() => PlacesEditor(app.store).all());

  Future<void> some(PlacesEditor editor) => editor.addAll(
    waypoints: [
      Waypoint(
        name: 'Ridge camp',
        latitude: 46.5,
        longitude: 8.25,
        elevation: 1820,
        note: 'Water all year',
      ),
      Waypoint(name: 'Spring', latitude: 46.6, longitude: 8.3),
    ],
    routes: [
      PlaceRoute(
        name: 'Ridge walk',
        points: [PlacePoint(0, 0), PlacePoint(0.01, 0), PlacePoint(0.02, 0)],
      ),
    ],
  );

  List<String> watchClipboard(WidgetTester tester) {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    return copied;
  }

  /// Takes any message off the bottom of the screen, so the next one shows
  /// at once and nothing is covered.
  Future<void> clearMessages(WidgetTester tester, ConnectedApp app) async {
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .clearSnackBars();
    await app.settle(2);
  }

  testWidgets('says how to start when there is nothing yet', (tester) async {
    final app = await open(tester);
    expect(find.text('Waypoints and routes'), findsOneWidget);
    expect(find.textContaining('No waypoints yet'), findsOneWidget);
    await app.tap(find.text('Routes'));
    expect(find.textContaining('No routes yet'), findsOneWidget);
    await app.close();
  });

  testWidgets('lists waypoints and routes with their details', (tester) async {
    final app = await open(tester, kept: some);
    expect(find.text('Ridge camp'), findsOneWidget);
    expect(find.text('46.50000, 8.25000\nWater all year'), findsOneWidget);
    expect(find.text('Spring'), findsOneWidget);
    await app.tap(find.text('Routes'));
    expect(find.text('Ridge walk'), findsOneWidget);
    expect(find.text('Points: 3 · 2.22 km'), findsOneWidget);
    await app.close();
  });

  testWidgets('adds a waypoint typed by hand, and checks what is typed', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byKey(const ValueKey('places-add')));
    await app.tap(find.byKey(const ValueKey('waypoint-save')));
    expect(find.text('Give it a name.'), findsOneWidget);
    expect(find.textContaining('Enter a latitude from -90'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('waypoint-name')), 'Hut');
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-latitude')),
      '95',
    );
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-longitude')),
      '8,5',
    );
    await app.tap(find.byKey(const ValueKey('waypoint-save')));
    expect(find.text('Give it a name.'), findsNothing);
    expect(find.textContaining('Enter a latitude from -90'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('waypoint-latitude')),
      '-46,25',
    );
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-elevation')),
      '1200',
    );
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-note')),
      'Locked in winter',
    );
    await app.tap(find.byKey(const ValueKey('waypoint-save')));
    expect(find.text('Waypoint saved.'), findsOneWidget);
    final w = (await places(app)).waypoints.single;
    expect(
      (w.name, w.latitude, w.longitude, w.elevation, w.note),
      ('Hut', -46.25, 8.5, 1200.0, 'Locked in winter'),
    );
    expect(find.text('Hut'), findsOneWidget);
    await app.close();
  });

  testWidgets('"Use my position" fills the coordinates, or says why not', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byKey(const ValueKey('places-add')));
    phone = null;
    await app.tap(find.byKey(const ValueKey('waypoint-my-position')));
    expect(
      find.text('Location is off or not allowed for NOTORYX Independent.'),
      findsOneWidget,
    );
    await clearMessages(tester, app);
    phone = const LatLng(46.1234567, 8.7654321);
    await app.tap(find.byKey(const ValueKey('waypoint-my-position')));
    expect(find.text('46.123457'), findsOneWidget);
    expect(find.text('8.765432'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('waypoint-name')), 'Here');
    await app.tap(find.byKey(const ValueKey('waypoint-save')));
    expect(
      (await places(app)).waypoints.single.at,
      const LatLng(46.123457, 8.765432),
    );
    await app.close();
  });

  testWidgets('the same waypoint is not saved twice', (tester) async {
    final app = await open(tester, kept: some);
    await app.tap(find.byKey(const ValueKey('places-add')));
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-name')),
      'Ridge camp',
    );
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-latitude')),
      '46.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-longitude')),
      '8.25',
    );
    await app.tap(find.byKey(const ValueKey('waypoint-save')));
    expect(find.text('This is already saved.'), findsOneWidget);
    expect((await places(app)).waypoints.length, 2);
    await app.close();
  });

  testWidgets('a waypoint can be copied, edited and shown on a map', (
    tester,
  ) async {
    final copied = watchClipboard(tester);
    final app = await open(tester, kept: some);
    await app.tap(find.text('Ridge camp'));
    expect(find.text('Height above sea level in metres: 1820'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('waypoint-copy')));
    await app.tap(find.byKey(const ValueKey('copy-as-decimal')));
    expect(copied, ['46.50000, 8.25000']);
    expect(find.text('Copied 46.50000, 8.25000'), findsOneWidget);

    await app.tap(find.text('Ridge camp'));
    await app.tap(find.byKey(const ValueKey('waypoint-edit')));
    expect(find.text('Edit waypoint'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('waypoint-name')),
      'High camp',
    );
    await app.tap(find.byKey(const ValueKey('waypoint-save')));
    final kept = await places(app);
    expect(kept.waypoints.map((w) => w.name), ['High camp', 'Spring']);
    expect(kept.waypoints.first.note, 'Water all year');

    await app.tap(find.text('High camp'));
    await app.tap(find.byKey(const ValueKey('waypoint-map')));
    final map = tester.widget<PositionMapScreen>(
      find.byType(PositionMapScreen),
    );
    expect(map.position, const LatLng(46.5, 8.25));
    expect(map.label, 'High camp');
    await app.close();
  });

  testWidgets('deleting a waypoint can be undone', (tester) async {
    final app = await open(tester, kept: some);
    await app.tap(find.text('Ridge camp'));
    await app.tap(find.byKey(const ValueKey('waypoint-delete')));
    expect(find.text('Waypoint deleted.'), findsOneWidget);
    expect((await places(app)).waypoints.map((w) => w.name), ['Spring']);
    await app.tap(find.text('Undo'));
    expect((await places(app)).waypoints.map((w) => w.name), [
      'Ridge camp',
      'Spring',
    ]);
    await app.close();
  });

  testWidgets('a waypoint is sent to a chat as a shared place', (tester) async {
    final app = await open(tester, kept: some);
    await app.tap(find.text('Ridge camp'));
    await app.tap(find.byKey(const ValueKey('waypoint-send')));
    expect(find.text('Alice'), findsOneWidget);
    await app.tap(find.text('#trail'));
    expect(app.radio.sentTexts, ['m:46.500000,8.250000|Ridge camp|poi']);
    expect(find.text('Sent to #trail.'), findsOneWidget);
    await app.close();
  });

  testWidgets('no place goes into a chat that is limited to an area', (
    tester,
  ) async {
    final app = await open(
      tester,
      kept: some,
      before: (app) =>
          app.store.saveSetting(areaMessagesSetting, '{"on":true,"radius":8}'),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(PlacesScreen)),
    )..read(areaMessagesProvider);
    await app.settle();
    container.read(limitedChatsProvider.notifier).setLimited('screen', 'c:1');
    await app.tap(find.text('Ridge camp'));
    await app.tap(find.byKey(const ValueKey('waypoint-send')));
    await app.tap(find.text('#trail'));
    expect(app.radio.sentTexts, isEmpty);
    expect(find.textContaining('can’t be limited to an area'), findsOneWidget);
    await app.close();
  });

  testWidgets('with the radio away the place waits to go out', (tester) async {
    final app = await open(tester, kept: some);
    await app.tap(find.text('Spring'));
    await app.setConnected(false);
    await app.tap(find.byKey(const ValueKey('waypoint-send')));
    await app.tap(find.text('Alice'));
    expect(app.radio.sentTexts, isEmpty);
    expect(find.text('Goes out when the radio is back'), findsOneWidget);
    final waiting = await app.run(
      () => app.store.threadSnapshot(app.radioKey, Threads.direct('01' * 32)),
    );
    expect(waiting.single.body, 'm:46.600000,8.300000|Spring|poi');
    await app.close();
  });

  testWidgets('a route can be renamed, shown, and deleted with undo', (
    tester,
  ) async {
    final app = await open(tester, kept: some);
    await app.tap(find.text('Routes'));
    await app.tap(find.text('Ridge walk'));
    await app.tap(find.byKey(const ValueKey('route-rename')));
    await tester.enterText(
      find.byKey(const ValueKey('places-name-field')),
      'Long way round',
    );
    await app.tap(find.text('Save'));
    expect((await places(app)).routes.single.name, 'Long way round');

    await app.tap(find.text('Long way round'));
    await app.tap(find.byKey(const ValueKey('route-map')));
    expect(find.byType(RouteMapScreen), findsOneWidget);
    expect(find.byType(PolylineLayer), findsOneWidget);
    await tester.pageBack();
    await app.settle();
    // The page takes a little longer to slide away.
    await tester.pump(const Duration(seconds: 1));

    await app.tap(find.text('Long way round'));
    await app.tap(find.byKey(const ValueKey('route-delete')));
    expect(find.text('Route deleted.'), findsOneWidget);
    expect((await places(app)).routes, isEmpty);
    await app.tap(find.text('Undo'));
    expect((await places(app)).routes.single.points.length, 3);
    await app.close();
  });

  testWidgets('imports a file, and says how many were added and skipped', (
    tester,
  ) async {
    final app = await open(tester, kept: some);
    picked = Uint8List.fromList(
      utf8.encode(
        '<gpx><wpt lat="46.5" lon="8.25"><name>Ridge camp</name></wpt>'
        '<wpt lat="47" lon="9"><name>Far hut</name></wpt>'
        '<wpt lat="47.5" lon="9"/>'
        '<wpt lat="200" lon="9"/>'
        '<trk><name>Old path</name><trkseg><trkpt lat="1" lon="1"/>'
        '<trkpt lat="1.1" lon="1"/></trkseg></trk></gpx>',
      ),
    );
    await app.tap(find.byKey(const ValueKey('places-import')));
    await app.tap(find.byKey(const ValueKey('places-import-file')));
    expect(find.text('Added: 3. Skipped: 2.'), findsOneWidget);
    final kept = await places(app);
    expect(kept.waypoints.map((w) => w.name), [
      'Ridge camp',
      'Spring',
      'Far hut',
      'Waypoint',
    ]);
    expect(kept.routes.map((r) => r.name), ['Ridge walk', 'Old path']);
    await app.close();
  });

  testWidgets('imports pasted text, whatever kind it is', (tester) async {
    final app = await open(tester);
    await app.tap(find.byKey(const ValueKey('places-import')));
    await app.tap(find.byKey(const ValueKey('places-import-paste')));
    await tester.enterText(
      find.byKey(const ValueKey('places-paste-field')),
      '{"type":"Feature","properties":{"name":"Pasted"},'
      '"geometry":{"type":"Point","coordinates":[8.5,46.5]}}',
    );
    await app.tap(find.byKey(const ValueKey('places-paste-import')));
    expect(find.text('Added: 1. Skipped: 0.'), findsOneWidget);
    expect((await places(app)).waypoints.single.name, 'Pasted');
    await app.close();
  });

  testWidgets('a file that cannot be used is turned down with the reason', (
    tester,
  ) async {
    final app = await open(tester);
    Future<void> import(List<int> bytes) async {
      await clearMessages(tester, app);
      picked = Uint8List.fromList(bytes);
      await app.tap(find.byKey(const ValueKey('places-import')));
      await app.tap(find.byKey(const ValueKey('places-import-file')));
    }

    await import(utf8.encode('hello there'));
    expect(find.text('That is not GPX, KML or GeoJSON.'), findsOneWidget);
    await import(Uint8List(maxPlacesInput + 1));
    expect(
      find.text('That is over 5 MB, which is too big to read.'),
      findsOneWidget,
    );
    await import(utf8.encode('{"type":"Point","coordinates":'));
    expect(
      find.text('That could not be read. It may be damaged.'),
      findsOneWidget,
    );
    await import(utf8.encode('<gpx></gpx>'));
    expect(
      find.text('There are no waypoints or routes in it.'),
      findsOneWidget,
    );
    expect((await places(app)).isEmpty, isTrue);
    await app.close();
  });

  testWidgets('exports everything, or one item, in each kind of file', (
    tester,
  ) async {
    final app = await open(tester, kept: some);
    for (final format in PlacesFormat.values) {
      await app.tap(find.byKey(const ValueKey('places-export-all')));
      await app.tap(find.byKey(ValueKey('places-export-all-${format.name}')));
      expect(find.text('File saved.'), findsOneWidget);
      await clearMessages(tester, app);
    }
    expect(saved.map((s) => s.$1), [
      'waypoints-and-routes.gpx',
      'waypoints-and-routes.kml',
      'waypoints-and-routes.geojson',
    ]);
    for (final (_, text) in saved) {
      final read = readPlaces(text) as PlacesRead;
      expect(read.waypoints.map((w) => w.name), ['Ridge camp', 'Spring']);
      expect(read.routes.single.name, 'Ridge walk');
    }

    saved.clear();
    await app.tap(find.text('Spring'));
    await app.tap(find.byKey(const ValueKey('waypoint-export')));
    await app.tap(find.byKey(const ValueKey('places-format-kml')));
    expect(saved.single.$1, 'Spring.kml');
    final one = readPlaces(saved.single.$2) as PlacesRead;
    expect(one.waypoints.single.name, 'Spring');
    expect(one.routes, isEmpty);

    saved.clear();
    await app.tap(find.text('Routes'));
    await app.tap(find.text('Ridge walk'));
    await app.tap(find.byKey(const ValueKey('route-export')));
    await app.tap(find.byKey(const ValueKey('places-format-gpx')));
    expect(saved.single.$1, 'Ridge-walk.gpx');
    expect(saved.single.$2, contains('<rte>'));
    await app.close();
  });

  testWidgets('the map layer draws pins and dashed routes until turned off', (
    tester,
  ) async {
    final app = await open(
      tester,
      kept: some,
      home: (_) => Scaffold(
        body: FlutterMap(
          options: const MapOptions(
            initialCenter: LatLng(46.5, 8.25),
            initialZoom: 12,
          ),
          children: const [PlacesLayer()],
        ),
      ),
    );
    expect(find.bySemanticsLabel('Ridge camp'), findsWidgets);
    // The other waypoint is off this part of the map.
    expect(find.byIcon(Icons.place), findsOneWidget);
    final lines = tester.widget<PolylineLayer>(find.byType(PolylineLayer));
    expect(lines.polylines.single.points.length, 3);
    expect(lines.polylines.single.pattern, isNot(const StrokePattern.solid()));

    await tester.tap(find.byIcon(Icons.place).first);
    await app.settle();
    expect(find.text('46.50000, 8.25000'), findsOneWidget);
    expect(find.text('Water all year'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await app.settle();

    await app.run(() => setPlacesLayer(app.store, false));
    expect(find.byType(PolylineLayer), findsNothing);
    expect(find.byType(MarkerLayer), findsNothing);
    await app.run(() => setPlacesLayer(app.store, true));
    expect(find.byType(MarkerLayer), findsOneWidget);
    await app.close();
  });

  testWidgets('a place shared in a chat can be saved as a waypoint', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final app = await open(
      tester,
      before: (app) => app.store.saveIncoming(
        app.radioKey,
        channelPost('Sam: 📍 46.50000,8.25000 Ridge camp', 1700000000, slot: 1),
      ),
      home: (_) => const ConversationScreen(
        thread: 'c:1',
        title: '#trail',
        isChannel: true,
      ),
    );
    expect(find.text('Show on map'), findsOneWidget);
    await app.tap(find.text('Save as waypoint'));
    expect(find.text('Add a waypoint'), findsOneWidget);
    expect(find.text('Ridge camp'), findsOneWidget);
    expect(find.text('46.5'), findsOneWidget);
    expect(find.text('8.25'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('waypoint-save')));
    final w = (await places(app)).waypoints.single;
    expect((w.name, w.at), ('Ridge camp', const LatLng(46.5, 8.25)));
    await app.close();
  });

  testWidgets('a recorded track can be saved as a route', (tester) async {
    late Track track;
    final app = await open(
      tester,
      before: (app) async {
        final id = await app.store.startTrack('Morning walk');
        for (var i = 0; i < 3; i++) {
          await app.store.addTrackPoint(
            id,
            latitude: 46 + i / 100,
            longitude: 8,
            altitude: 500.0 + i,
          );
        }
        await app.store.endOpenTracks();
        track = (await app.store.watchTracks().first).single;
      },
      home: (_) =>
          Builder(builder: (context) => TrackDetailScreen(track: track)),
    );
    await app.tap(find.byKey(const ValueKey('track-save-as-route')));
    expect(find.text('Saved as a route.'), findsOneWidget);
    final route = (await places(app)).routes.single;
    expect(route.name, 'Morning walk');
    expect(route.points, [
      PlacePoint(46, 8, elevation: 500),
      PlacePoint(46.01, 8, elevation: 501),
      PlacePoint(46.02, 8, elevation: 502),
    ]);
    await clearMessages(tester, app);
    await app.tap(find.byKey(const ValueKey('track-save-as-route')));
    expect(find.text('This is already saved.'), findsOneWidget);
    expect((await places(app)).routes.length, 1);
    await app.close();
  });

  testWidgets('fits in German at a large text size', (tester) async {
    final app = await open(
      tester,
      kept: some,
      locale: const Locale('de'),
      textScale: 2,
    );
    expect(find.text('Wegpunkte und Routen'), findsOneWidget);
    await app.tap(find.text('Ridge camp'));
    expect(find.text('An einen Chat senden'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
