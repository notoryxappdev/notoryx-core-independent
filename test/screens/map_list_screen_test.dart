// What's on the map as a list, and the ways positions are written.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/distance_text.dart';
import 'package:notoryx_core/app/favourites_view.dart';
import 'package:notoryx_core/app/grid.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/range_rings.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/appearance_screen.dart';
import 'package:notoryx_core/screens/coordinates_view.dart';
import 'package:notoryx_core/screens/map_list_screen.dart';
import 'package:notoryx_core/screens/node_page.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    bool radioKnows = true,
    LatLng? phone,
    bool waypoints = true,
    Widget Function(ConnectedApp app)? home,
  }) => ConnectedApp.open(
    tester,
    home: home ?? (app) => MapListScreen(radioKey: app.radioKey),
    prepare: (radio) {
      if (radioKnows) {
        radio
          ..latitude = 35.20
          ..longitude = -80.80;
      }
      radio.contacts.addAll([
        contactFrame(
          'Far Relay',
          keyByte: 2,
          type: NodeType.repeater,
          latitude: 35.30,
          longitude: -80.80,
          lastModified: 11,
        ),
        contactFrame(
          'Near Relay',
          keyByte: 3,
          type: NodeType.repeater,
          latitude: 35.20,
          longitude: -80.79,
          lastModified: 12,
        ),
      ]);
    },
    before: (app) async {
      if (!waypoints) return;
      await PlacesEditor(app.store).addAll(
        waypoints: [
          Waypoint(name: 'Spring', latitude: 35.1, longitude: -80.8),
          Waypoint(name: 'Camp', latitude: 35.21, longitude: -80.8),
        ],
      );
    },
    overrides: [
      distanceUnitProvider.overrideWithValue(DistanceUnit.metric),
      allowedPhonePositionProvider.overrideWithValue(() async => phone),
    ],
  );

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  testWidgets('nearest first, with distance and direction', (tester) async {
    final app = await open(tester);
    expect(find.text('Nearest first, measured from your radio'), findsOne);
    expect(top(tester, 'Near Relay'), lessThan(top(tester, 'Far Relay')));
    expect(find.textContaining('909 m E ·'), findsOneWidget);
    expect(find.textContaining('11.1 km N ·'), findsOneWidget);
    // Alice shares no position, so isn't on the map.
    expect(find.text('Alice'), findsNothing);
    expect(top(tester, 'Camp'), lessThan(top(tester, 'Spring')));
    expect(top(tester, 'Far Relay'), lessThan(top(tester, 'Camp')));
    expect(find.text('11.1 km S'), findsOneWidget);
    await app.close();
  });

  testWidgets('nodes and waypoints open', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('Near Relay'));
    await tester.scrollUntilVisible(
      find.byKey(const Key('node-copy-position')),
      150,
      scrollable: find
          .descendant(
            of: find.byType(NodePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await app.settle(2);
    expect(find.text('35.20000, -80.79000'), findsOneWidget);
    await app.tap(find.byKey(const Key('node-copy-position')));
    expect(find.text('Maidenhead'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await app.settle();
    await app.tap(find.byTooltip('Back'));
    await app.settle();
    await app.tap(find.text('Camp'));
    expect(find.byKey(const ValueKey('waypoint-edit')), findsOneWidget);
    await app.close();
  });

  testWidgets('without a position they go by name', (tester) async {
    final app = await open(tester, radioKnows: false, waypoints: false);
    expect(
      find.text('By name, because your position isn’t known'),
      findsOneWidget,
    );
    expect(top(tester, 'Far Relay'), lessThan(top(tester, 'Near Relay')));
    expect(find.textContaining('No waypoints yet'), findsOneWidget);
    await app.close();
  });

  testWidgets('the phone stands in for a radio with no position', (
    tester,
  ) async {
    final app = await open(
      tester,
      radioKnows: false,
      phone: const LatLng(35.29, -80.8),
    );
    expect(find.text('Nearest first, measured from this phone'), findsOne);
    expect(top(tester, 'Far Relay'), lessThan(top(tester, 'Near Relay')));
    await app.close();
  });

  testWidgets('only favourites when the map shows only those', (tester) async {
    final app = await open(tester);
    await app.run(() => setFavouritesOnly(app.store, true));
    expect(find.text('No nodes have shared a position yet.'), findsOneWidget);
    await app.close();
  });

  testWidgets('any format can be copied, and grids stop near the poles', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    var at = const LatLng(48.8582, 2.2945);
    final app = await open(
      tester,
      home: (_) => Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showCoordinatesSheet(context, at),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await app.tap(find.text('open'));
    await app.tap(find.byKey(const ValueKey('copy-as-mgrs')));
    expect(copied, ['31U DQ 48251 11932']);
    expect(find.text('Copied 31U DQ 48251 11932'), findsOneWidget);
    at = const LatLng(88, 10);
    await app.tap(find.text('open'));
    expect(find.text('Not used this close to the poles'), findsNWidgets(2));
    await app.close();
  });

  testWidgets('the format is chosen in the settings and used at once', (
    tester,
  ) async {
    final app = await open(
      tester,
      home: (_) => const Column(
        children: [
          Expanded(child: AppearanceScreen()),
          Material(child: PositionLine(LatLng(48.8582, 2.2945))),
        ],
      ),
    );
    expect(find.text('48.85820, 2.29450'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('coordinate-format')),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await app.tap(find.byKey(const Key('coordinate-format')));
    await app.tap(find.byKey(const Key('coordinate-format-utm')));
    expect(find.text('31U 448252 5411933'), findsOneWidget);
    expect(await app.run(() => app.store.setting(coordinateFormatKey)), 'utm');
    await app.close();
  });
}
