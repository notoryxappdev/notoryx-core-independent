// What lies over the map: quick chips, the count with its legend, zoom
// buttons, the card of a tapped node, and the toolbar on a low screen.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/map_filter.dart';
import 'package:notoryx_core/app/map_place.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';
import '../support/tabs.dart';

void main() {
  Finder key(String name) => find.byKey(Key(name));

  void nodes(ScriptedRadio radio) => radio
    ..latitude = 35.20
    ..longitude = -80.80
    ..contacts.addAll([
      contactFrame(
        'Ridge RPT',
        keyByte: 2,
        type: NodeType.repeater,
        latitude: 35.25,
        longitude: -80.75,
        lastModified: 11,
      ),
      contactFrame(
        'Alice',
        keyByte: 3,
        latitude: 35.15,
        longitude: -80.85,
        lastModified: 12,
      ),
    ]);

  Future<ConnectedApp> open(
    WidgetTester tester, {
    bool home = false,
    void Function(ScriptedRadio radio)? prepare,
    double textScale = 1,
    Size size = const Size(390, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      textScale: textScale,
      home: (app) => home
          ? HomeScreen(radioKey: app.radioKey, radioName: 'Base')
          : Scaffold(body: MapTab(radioKey: app.radioKey)),
      prepare: prepare ?? nodes,
      overrides: [
        mapTilesProvider.overrideWithValue(null),
        deepLinkProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
  }

  MapCamera camera(WidgetTester tester) =>
      tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera;

  testWidgets('chips filter with one tap, and the count tells', (tester) async {
    final app = await open(tester);
    expect(find.text('Nodes: 2'), findsOneWidget);

    await app.tap(key('map-chip-repeaters'));
    expect(find.bySemanticsLabel('Alice'), findsNothing);
    expect(find.bySemanticsLabel('Ridge RPT'), findsOneWidget);
    expect(find.text('Nodes: 2'), findsNothing);

    await app.tap(key('map-chip-people'));
    expect(find.bySemanticsLabel('Alice'), findsOneWidget);
    expect(find.bySemanticsLabel('Ridge RPT'), findsNothing);

    // Neither node ever sent readings.
    await app.tap(key('map-chip-all'));
    await app.tap(key('map-chip-readings'));
    expect(find.bySemanticsLabel('Alice'), findsNothing);
    await app.tap(key('map-chip-all'));
    expect(find.bySemanticsLabel('Alice'), findsOneWidget);
    expect(find.text('Nodes: 2'), findsOneWidget);

    await tester.tap(key('map-count-open'));
    await app.settle();
    expect(find.text('People: 1'), findsOneWidget);
    expect(find.text('Repeaters: 1'), findsOneWidget);
    expect(find.text('Square: a repeater'), findsOneWidget);
    await app.close();
  });

  testWidgets('a tapped node shows in a card, with the map still there', (
    tester,
  ) async {
    final app = await open(tester);
    await tester.tap(find.bySemanticsLabel('Alice'));
    await app.settle();
    expect(key('map-card-message'), findsOneWidget);
    expect(find.textContaining('No route yet'), findsOneWidget);
    expect(find.textContaining('7.2 km'), findsOneWidget);

    await tester.tap(key('map-card-close'));
    await app.settle();
    expect(key('map-card-details'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Ridge RPT'));
    await app.settle();
    expect(key('map-card-message'), findsNothing);
    await tester.tap(key('map-card-details'));
    await app.settle();
    expect(find.text('Distance from your radio'), findsOneWidget);
    await app.close();
  });

  testWidgets('zooms, and is where it was left after another tab', (
    tester,
  ) async {
    final app = await open(tester, home: true);
    await app.tap(tab('Map'));
    final before = camera(tester).zoom;
    await app.tap(key('map-zoom-in'));
    expect(camera(tester).zoom, closeTo(before + 1, 0.01));
    await app.tap(key('map-zoom-out'));
    expect(camera(tester).zoom, closeTo(before, 0.01));

    tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .move(const LatLng(47, 11), 9);
    await app.settle();
    await app.tap(tab('Chats'));
    await app.tap(tab('Map'));
    expect(camera(tester).center.latitude, closeTo(47, 0.01));
    expect(camera(tester).zoom, closeTo(9, 0.01));

    // Under the cover nothing tells where the person was looking.
    ProviderScope.containerOf(tester.element(find.byType(HomeScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(camera(tester).center.latitude, isNot(closeTo(47, 1)));
    await app.close();
  });

  testWidgets('opened before any node had a place, it fits the nodes later', (
    tester,
  ) async {
    final app = await open(tester, home: true, prepare: (_) {});
    await app.tap(tab('Map'));
    expect(camera(tester).zoom, lessThan(3));
    await app.tap(tab('Nodes'));
    nodes(app.radio);
    await app.run(() => app.sync.readAllContacts());
    await app.tap(tab('Map'));
    expect(camera(tester).center.latitude, closeTo(35.2, 0.1));
    expect(camera(tester).zoom, greaterThan(9));
    await app.close();
  });

  testWidgets('another radio while the map is open gets a place of its own', (
    tester,
  ) async {
    final app = await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MapTab)),
    );
    void move(double latitude) => tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .move(LatLng(latitude, 11), 9);
    move(47);
    final before = container.read(mapPlaceProvider);
    expect(before.last!.centre.latitude, 47);
    // What a change of radio does.
    container.invalidate(mapPlaceProvider);
    await app.settle();
    final after = container.read(mapPlaceProvider);
    expect(after, isNot(same(before)));
    expect(after.last, isNull);
    move(48);
    await app.settle();
    expect(after.last!.centre.latitude, 48);
    expect(before.last!.centre.latitude, 47);
    await app.close();
  });

  testWidgets('a screen reader gets the list first', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final app = await open(tester);
    expect(find.byType(FlutterMap), findsNothing);
    expect(find.text('Ridge RPT'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('map-list-show-map')));
    expect(find.byType(FlutterMap), findsOneWidget);
    await app.close();
  });

  testWidgets('packets are only filtered while they are drawn', (tester) async {
    final app = await open(tester);
    expect(key('map-filter'), findsNothing);
    expect(key('map-nodes'), findsOneWidget);
    await app.tap(key('map-traffic'));
    expect(key('map-filter'), findsOneWidget);
    await app.close();
  });

  testWidgets('a low screen keeps the icons and drops the words', (
    tester,
  ) async {
    var app = await open(tester);
    Finder word() =>
        find.descendant(of: key('map-nodes'), matching: find.text('Filter'));
    expect(word(), findsOneWidget);
    await app.close();
    app = await open(tester, size: const Size(800, 400));
    expect(word(), findsNothing);
    expect(find.byTooltip('Choose which nodes show'), findsOneWidget);
    for (final tool in ['map-nodes', 'map-options']) {
      expect(tester.getSize(key(tool)).width, greaterThanOrEqualTo(48));
    }
    await app.close();
  });

  for (final size in const [Size(360, 640), Size(720, 340)]) {
    testWidgets('fits $size with text twice as large', (tester) async {
      final app = await open(tester, size: size, textScale: 2);
      await tester.tap(key('map-count-open'));
      await app.settle();
      await tester.tap(key('map-count-open'));
      await app.settle();
      await tester.tap(find.bySemanticsLabel('Alice'), warnIfMissed: false);
      await app.settle();
      expect(tester.takeException(), isNull);
      await app.close();
    });
  }

  test('the readings filter is kept and gives way to all', () {
    const only = MapFilter(readings: true);
    expect(only.hides, isTrue);
    expect(MapFilter.decode(only.encode()).readings, isTrue);
    expect(const MapFilter().hides, isFalse);
  });
}
