import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/elevation.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/line_of_sight_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;

import '../support/connected_app.dart';
import '../support/fake_elevation.dart';
import '../support/radio_frames.dart';

void main() {
  late ElevationFetch fetch;
  var requests = 0;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Size size = const Size(500, 3200),
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    requests = 0;
    return ConnectedApp.open(
      tester,
      home: (_) => const LineOfSightScreen(),
      locale: locale,
      textScale: textScale,
      prepare: (radio) => radio
        ..latitude = 40
        ..longitude = -75
        ..contacts.addAll([
          contactFrame(
            'Ridge Relay',
            keyByte: 2,
            type: NodeType.repeater,
            latitude: 40.05,
            longitude: -75,
            lastModified: 11,
          ),
          contactFrame(
            'Sam',
            keyByte: 3,
            latitude: 40.03,
            longitude: -74.95,
            lastModified: 12,
          ),
          contactFrame('Nowhere', keyByte: 4, lastModified: 13),
        ]),
      overrides: [
        mapTilesProvider.overrideWithValue(null),
        elevationFetchProvider.overrideWithValue((points, stop) {
          requests++;
          return fetch(points, stop);
        }),
        elevationWaitProvider.overrideWithValue((_) async {}),
      ],
    );
  }

  // A 30 metre hill half way to Ridge Relay.
  setUp(
    () => fetch = groundLike(
      (at) => (at.latitude - 40.025).abs() < 0.003 ? 30 : 0,
    ),
  );

  Finder keyed(String key) => find.byKey(ValueKey(key));
  String status(WidgetTester tester) =>
      tester.widget<Text>(keyed('los-status')).data!;

  testWidgets('checks the first two when asked, and finds the hill', (
    tester,
  ) async {
    final app = await open(tester);
    expect(requests, 0);
    expect(status(tester), startsWith('Not checked yet'));
    await app.tap(keyed('los-check'));
    expect(requests, 1);
    expect(status(tester), startsWith('Blocked'));
    expect(keyed('los-blocked-0'), findsOneWidget);
    expect(find.textContaining('above the direct line'), findsWidgets);
    expect(find.textContaining('ignores trees and buildings'), findsOneWidget);
    await app.tap(keyed('los-blocked-0'));

    // Raising both antennas clears it at once, from the same heights.
    for (final end in ['A', 'B']) {
      await tester.drag(keyed('los-height-$end'), const Offset(600, 0));
      await app.settle(2);
    }
    expect(status(tester), startsWith('Clear'));
    expect(keyed('los-blocked-0'), findsNothing);
    expect(requests, 1);
    await app.close();
  });

  testWidgets('tapping two markers checks them', (tester) async {
    final app = await open(tester);
    final sam = find.bySemanticsLabel('Sam');
    await app.tap(sam);
    expect(requests, 0);
    await app.tap(find.bySemanticsLabel('Ridge Relay'));
    expect(requests, 1);
    expect(find.text('Sam to Ridge Relay'), findsOneWidget);
    await app.close();
  });

  testWidgets('an end can be picked from the list', (tester) async {
    final app = await open(tester);
    await app.tap(keyed('los-end-B'));
    expect(find.text('Nowhere'), findsNothing);
    await tester.enterText(keyed('los-search'), 'sam');
    await app.settle();
    await app.tap(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Sam')),
    );
    // Only one end was picked, so nothing is asked for yet.
    expect(requests, 0);
    await app.tap(keyed('los-end-A'));
    await app.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Ridge Relay'),
      ),
    );
    expect(requests, 1);
    expect(find.text('Ridge Relay to Sam'), findsOneWidget);
    await app.close();
  });

  testWidgets('findings go with the point they were for', (tester) async {
    final app = await open(tester);
    await app.tap(keyed('los-add'));
    await app.tap(find.bySemanticsLabel('Sam'));
    await app.tap(find.bySemanticsLabel('Point 1'));
    expect(find.text('Sam to Point 1'), findsOneWidget);
    expect(requests, 1);
    await app.tap(keyed('los-clear'));
    await app.tap(find.widgetWithText(FilledButton, 'Remove'));
    // The next one has the same name, but nobody asked about it.
    await app.tap(keyed('los-add'));
    expect(find.text('Point 1'), findsWidgets);
    expect(find.text('Sam to Point 1'), findsNothing);
    expect(requests, 1);
    await app.close();
  });

  testWidgets('missing ground is unknown, not clear', (tester) async {
    fetch = groundLike((at) => (at.latitude - 40.025).abs() < 0.003 ? null : 0);
    final app = await open(tester);
    await app.tap(keyed('los-check'));
    expect(status(tester), startsWith('Unknown'));
    expect(find.textContaining('Ground heights are missing'), findsOneWidget);
    await app.close();
  });

  testWidgets('a failure is told, and Try again works', (tester) async {
    final hill = fetch;
    fetch = noInternet;
    final app = await open(tester);
    await app.tap(keyed('los-check'));
    expect(find.textContaining('Couldn’t get ground heights'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    fetch = hill;
    await app.tap(find.text('Try again'));
    expect(status(tester), startsWith('Blocked'));
    await app.close();
  });

  testWidgets('points are added by holding the map, renamed and removed', (
    tester,
  ) async {
    final app = await open(tester);
    await tester.longPressAt(
      tester.getCenter(find.byType(FlutterMap)) + const Offset(-90, 60),
    );
    await app.settle();
    expect(keyed('los-added-1'), findsOneWidget);
    await app.tap(find.byTooltip('Rename Point 1'));
    await tester.enterText(keyed('los-name'), 'Water tower');
    await app.tap(find.text('Save'));
    expect(
      find.descendant(
        of: keyed('los-added-1'),
        matching: find.text('Water tower'),
      ),
      findsOneWidget,
    );
    await app.tap(keyed('los-add'));
    expect(keyed('los-added-2'), findsOneWidget);
    await app.tap(keyed('los-clear'));
    await app.tap(find.widgetWithText(FilledButton, 'Remove'));
    expect(keyed('los-added-1'), findsNothing);
    expect(keyed('los-added-2'), findsNothing);
    await app.close();
  });

  for (final (name, size, locale) in [
    ('a small phone', const Size(320, 640), const Locale('de')),
    ('a phone on its side', const Size(740, 340), const Locale('ru')),
  ]) {
    testWidgets('fits $name with large text', (tester) async {
      final app = await open(tester, size: size, locale: locale, textScale: 2);
      final panel = find
          .descendant(
            of: keyed('terrain-panel'),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final key in ['los-check', 'los-blocked-0', 'los-add']) {
        await tester.scrollUntilVisible(keyed(key), 150, scrollable: panel);
        await app.settle(2);
        if (key == 'los-check') await app.tap(keyed(key));
      }
      expect(tester.takeException(), isNull);
      await app.close();
    });
  }
}
