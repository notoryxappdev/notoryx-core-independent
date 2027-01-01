import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/open_connect.dart';

import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/units.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/range_rings.dart' show DistanceUnit;
import 'package:notoryx_core/app/traffic.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/main.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/line_of_sight_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart';
import 'package:notoryx_core/screens/node_details.dart';
import 'package:notoryx_core/screens/range_rings_layer.dart';
import 'package:flutter_map/flutter_map.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';
import '../support/tabs.dart';

class _Connector implements RadioConnector {
  _Connector(this.newLink);

  final FakeRadioLink Function() newLink;

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => Stream.value(
    const BleTarget(deviceId: 'aa', label: 'MeshCore-Base', rssi: -60),
  );

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async => newLink();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  LatLng? phone;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> openMap(
    WidgetTester tester, {
    List<List<int>> extra = const [],
  }) async {
    db = MeshDatabase.inMemory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          phoneRegionProvider.overrideWithValue(const Locale('de', 'DE')),
          radioConnectorProvider.overrideWithValue(
            _Connector(() {
              final link = FakeRadioLink();
              ScriptedRadio(link)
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
                  contactFrame('No Position', keyByte: 3, lastModified: 12),
                  ...extra,
                ]);
              return link;
            }),
          ),
          messageNotifierProvider.overrideWithValue(FakeNotifier()),
          foregroundCheckProvider.overrideWithValue(() => true),
          mapTilesProvider.overrideWithValue(null),
          phonePositionProvider.overrideWithValue(() async => phone),
          deepLinkProvider.overrideWith((ref) => Stream.empty()),
        ],
        child: const NotoryxApp(),
      ),
    );
    await settle(tester);
    await openConnect(tester);
    await tester.tap(find.text('MeshCore-Base'));
    await settle(tester);
    await tester.tap(tab('Map'));
    await settle(tester);
  }

  Future<void> cleanUp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('shows nodes that share a position and your radio', (
    tester,
  ) async {
    await openMap(tester);
    expect(find.bySemanticsLabel('Ridge RPT'), findsOneWidget);
    expect(find.bySemanticsLabel('No Position'), findsNothing);
    expect(find.bySemanticsLabel('Your radio'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('tapping a node shows its details with distance', (tester) async {
    await openMap(tester);
    await tester.tap(find.bySemanticsLabel('Ridge RPT'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('map-card-details')));
    await settle(tester);
    expect(find.text('Repeater'), findsOneWidget);
    expect(
      find.text('Repeater · No route yet (messages flood)'),
      findsOneWidget,
    );
    expect(find.text('Distance from your radio'), findsOneWidget);
    expect(find.text('7.2 km'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('my location shows the phone, or says location is off', (
    tester,
  ) async {
    phone = null;
    await openMap(tester);
    await tester.tap(find.byTooltip('Go to my location'));
    await settle(tester);
    expect(find.textContaining('Location is off'), findsOneWidget);

    phone = const LatLng(35.22, -80.84);
    await tester.tap(find.byTooltip('Go to my location'));
    await settle(tester);
    expect(find.bySemanticsLabel('You'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('Traffic draws heard packets with a route card and legend', (
    tester,
  ) async {
    await openMap(tester);
    expect(find.byKey(const Key('traffic-card')), findsNothing);
    await tester.tap(find.byKey(const Key('map-traffic')));
    await settle(tester);
    expect(find.text('Listening for packets…'), findsOneWidget);
    expect(find.text('Acknowledgement'), findsOneWidget);

    // A channel message flooded through Ridge RPT (key 02…) and an
    // unknown repeater 7F.
    final traffic = ProviderScope.containerOf(
      tester.element(find.byType(MapTab)),
    ).read(trafficProvider.notifier);
    traffic.heard(
      RxLog(snr: 6.5, rssi: -88, packet: [0x15, 0x02, 0x02, 0x7f, 0x11]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ridge RPT → 7F → Base'), findsOneWidget);
    expect(find.text('Channel message'), findsWidgets);
    expect(find.text('Last hop 7F · 6.50 dB'), findsOneWidget);
    expect(find.textContaining('Flood 2 · -88 dBm'), findsOneWidget);
    expect(find.text('Not on map: 7F'), findsOneWidget);

    // Tapping the card shows the packet stop by stop.
    await tester.tap(find.byKey(const Key('traffic-card')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Packet details'), findsOneWidget);
    expect(find.text('Base (This radio)'), findsOneWidget);
    expect(find.text('7F · Not on map'), findsOneWidget);
    await tester.drag(find.text('Packet details'), const Offset(0, -500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Raw packet, 5 bytes'), findsOneWidget);
    expect(find.text('15 02 02 7F 11'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // It plays out and the layer goes quiet again.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(
      ProviderScope.containerOf(tester.element(find.byType(MapTab)))
          .read(trafficProvider)
          .busy,
      isFalse,
    );

    await tester.tap(find.byKey(const Key('map-traffic')));
    await settle(tester);
    expect(find.byKey(const Key('traffic-card')), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('line of sight opens from the options menu', (tester) async {
    await openMap(tester);
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    final option = find.byKey(const Key('map-line-of-sight'));
    await tester.ensureVisible(option);
    await tester.pump();
    await tester.tap(option);
    await settle(tester);
    expect(find.byType(LineOfSightScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('los-check')), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('the options menu holds the other map tools', (tester) async {
    await openMap(tester);
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    expect(find.text('Offline map packs'), findsOneWidget);
    expect(find.text('Zone & trail alerts'), findsOneWidget);
    await tester.tap(find.text('Zone & trail alerts'));
    await settle(tester);
    expect(find.textContaining('No zones yet'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('the options menu opens the list of what is on the map', (
    tester,
  ) async {
    await openMap(tester);
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    expect(find.text('Download a map area'), findsOneWidget);
    await tester.tap(find.text('What’s on the map, as a list'));
    await settle(tester);
    expect(
      find.text('Nearest first, measured from your radio'),
      findsOneWidget,
    );
    expect(find.text('Ridge RPT'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('the options menu shows and hides waypoints and routes', (
    tester,
  ) async {
    await openMap(tester);
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    // On until turned off.
    await tester.tap(find.text('Hide waypoints and routes'));
    await settle(tester);
    expect(
      await tester.runAsync(() => MeshStore(db).setting('map.placesLayer')),
      '0',
    );
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    await tester.tap(find.text('Show waypoints and routes'));
    await settle(tester);
    expect(
      await tester.runAsync(() => MeshStore(db).setting('map.placesLayer')),
      '1',
    );
    await cleanUp(tester);
  });

  test('helpers format time, routes and distance', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000);
    expect(timeAgo(0, now), 'never');
    expect(timeAgo(1700000000 - 30, now), 'just now');
    expect(timeAgo(1700000000 - 600, now), '10 min ago');
    expect(timeAgo(1700000000 - 7200, now), '2 h ago');
    expect(timeAgo(1700000000 - 86400 * 3, now), '3 days ago');
    expect(routeText(pathUnknown), 'No route yet (messages flood)');
    expect(routeText(0), 'Direct');
    expect(routeText(0x42), '2 hops');
    expect(
      distanceText(
        const LatLng(0, 0),
        const LatLng(0, 0.001),
        DistanceUnit.metric,
      ),
      '111 m',
    );
  });

  testWidgets('a node not heard for a day is faded and said to be stale', (
    tester,
  ) async {
    final old = DateTime.now()
        .subtract(const Duration(days: 3))
        .millisecondsSinceEpoch;
    await openMap(
      tester,
      extra: [
        contactFrame(
          'Old Hill',
          keyByte: 4,
          type: NodeType.repeater,
          latitude: 35.10,
          longitude: -81.40,
          lastModified: 13,
          lastAdvert: old ~/ 1000,
        ),
      ],
    );
    final stale = find.bySemanticsLabel(RegExp(r'^Old Hill, stale · '));
    expect(stale, findsOneWidget);
    expect(
      find.ancestor(
        of: stale,
        matching: find.byWidgetPredicate(
          (w) => w is Opacity && w.opacity == 0.45,
        ),
      ),
      findsOneWidget,
    );
    // Never heard is never stale.
    expect(find.bySemanticsLabel('Ridge RPT'), findsOneWidget);
    // The Contacts list says so in words, with an icon.
    await tester.tap(tab('Nodes'));
    await settle(tester);
    expect(find.text('stale · 3 days ago'), findsOneWidget);
    expect(find.byIcon(Icons.history_toggle_off), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('range rings toggle from the options menu', (tester) async {
    await openMap(tester);
    expect(find.byType(RangeRingsLayer), findsNothing);
    // Bring the radio to the middle of the map, where the rings have room.
    final radio = tester.getCenter(find.byIcon(Icons.router));
    await tester.timedDragFrom(
      radio,
      tester.getCenter(find.byType(FlutterMap)) - radio,
      const Duration(milliseconds: 600),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    await tester.tap(find.text('Show range rings'));
    await settle(tester);
    expect(find.byType(RangeRingsLayer), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'\d (m|km|mi)$')).evaluate().length,
      inInclusiveRange(1, 4),
    );
    expect(find.bySemanticsLabel(RegExp('^Range rings at ')), findsOneWidget);
    // Every ring label and compass letter is on the map and clear of the
    // toolbar down the right.
    final map = tester.getRect(find.byType(FlutterMap));
    final toolbarLeft = tester
        .getRect(find.byKey(const Key('map-options')))
        .left;
    final chips = find.descendant(
      of: find.byType(RangeRingsLayer),
      matching: find.byType(Text),
    );
    expect(chips.evaluate().length, inInclusiveRange(5, 8));
    for (final chip in chips.evaluate()) {
      final rect = tester.getRect(find.byWidget(chip.widget));
      expect(map.contains(rect.topLeft), isTrue, reason: '$rect off the map');
      expect(
        map.contains(rect.bottomRight),
        isTrue,
        reason: '$rect off the map',
      );
      expect(
        rect.right,
        lessThanOrEqualTo(toolbarLeft),
        reason: '$rect under the toolbar',
      );
    }
    // With Traffic on and a route showing, the rings shrink toward the card
    // along the bottom. In this small window the radio sits just above the
    // card, so the rings stay at their smallest: the labels and N, E, W
    // stay above the card, and only S may sit on it.
    await tester.tap(find.byKey(const Key('map-traffic')));
    await settle(tester);
    ProviderScope.containerOf(tester.element(find.byType(MapTab)))
        .read(trafficProvider.notifier)
        .heard(
          RxLog(snr: 6.5, rssi: -88, packet: [0x15, 0x02, 0x02, 0x7f, 0x11]),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    final cardTop = tester.getRect(find.byKey(const Key('traffic-card'))).top;
    final radioAt = tester.getCenter(find.byIcon(Icons.router));
    for (final chip in chips.evaluate()) {
      final text = (chip.widget as Text).data;
      final rect = tester.getRect(find.byWidget(chip.widget));
      // Close to the radio, not sized to the whole view.
      expect(
        (rect.center - radioAt).distance,
        lessThan(120),
        reason: '$text at $rect is far from the radio',
      );
      if (text == 'S') continue;
      expect(
        rect.bottom,
        lessThanOrEqualTo(cardTop),
        reason: '$text at $rect under the card',
      );
    }
    await tester.tap(find.byKey(const Key('map-traffic')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    await tester.tap(find.text('Hide range rings'));
    await settle(tester);
    expect(find.byType(RangeRingsLayer), findsNothing);
    await cleanUp(tester);
  });
}
