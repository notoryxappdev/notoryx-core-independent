import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/elevation.dart';
import 'package:notoryx_core/app/terrain_coverage.dart';
import 'package:notoryx_core/app/terrain_survey.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/terrain_coverage_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_elevation.dart';

void main() {
  late ElevationFetch fetch;
  var requests = 0;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Size size = const Size(500, 3200),
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool positioned = true,
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    requests = 0;
    return ConnectedApp.open(
      tester,
      home: (_) => const TerrainCoverageScreen(),
      locale: locale,
      textScale: textScale,
      prepare: (radio) {
        if (!positioned) return;
        radio
          ..latitude = 40
          ..longitude = -75;
      },
      overrides: [
        mapTilesProvider.overrideWithValue(null),
        elevationFetchProvider.overrideWithValue((points, stop) {
          requests++;
          return fetch(points, stop);
        }),
        elevationWaitProvider.overrideWithValue((_) async {}),
        coverageWorkerProvider.overrideWithValue(
          (question) async => estimateCoverage(question),
        ),
      ],
    );
  }

  setUp(() => fetch = flatGround);

  Finder keyed(String key) => find.byKey(ValueKey(key));
  String share(WidgetTester tester, String grade) =>
      tester.widget<Text>(keyed('terrain-share-$grade')).data!;

  testWidgets('estimates from the radio’s position, and says it’s a guess', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('Antenna at your radio’s position'), findsOneWidget);
    expect(find.textContaining('ignores trees and buildings'), findsOneWidget);
    expect(requests, 0);
    await app.tap(keyed('terrain-estimate'));
    expect(requests, 11);
    expect(find.byType(CoverageDots), findsOneWidget);
    expect(share(tester, 'strong'), endsWith('%'));
    expect(find.textContaining('Farthest place reached'), findsOneWidget);
    expect(find.textContaining('22 dBm'), findsOneWidget);
    expect(keyed('terrain-share-unknown'), findsNothing);

    // Another height is worked out from the same ground.
    await app.tap(keyed('terrain-height-40'));
    expect(requests, 11);
    expect(find.byType(CoverageDots), findsOneWidget);
    await app.close();
  });

  testWidgets('missing ground is shown as unknown', (tester) async {
    fetch = groundLike((at) => at.latitude > 40.001 ? null : 0);
    final app = await open(tester);
    await app.tap(keyed('terrain-estimate'));
    expect(share(tester, 'unknown'), isNot('0%'));
    expect(find.text('Unknown, ground height missing'), findsOneWidget);
    await app.close();
  });

  testWidgets('a failure is told, and Try again works', (tester) async {
    fetch = noInternet;
    final app = await open(tester);
    await app.tap(keyed('terrain-estimate'));
    expect(find.textContaining('Couldn’t get ground heights'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    fetch = flatGround;
    await app.tap(find.text('Try again'));
    expect(find.byType(CoverageDots), findsOneWidget);
    expect(find.textContaining('Couldn’t get ground heights'), findsNothing);
    await app.close();
  });

  testWidgets('keeps a place at two heights and says which is best', (
    tester,
  ) async {
    final app = await open(tester, positioned: false);
    await app.tap(keyed('terrain-middle'));
    await app.tap(keyed('terrain-estimate'));
    await app.tap(keyed('terrain-keep'));
    expect(find.text('Spot kept.'), findsOneWidget);
    await app.tap(keyed('terrain-keep'));
    expect(find.textContaining('already kept'), findsOneWidget);
    await app.tap(keyed('terrain-height-40'));
    await app.tap(keyed('terrain-keep'));
    expect(keyed('terrain-kept-A'), findsOneWidget);
    expect(keyed('terrain-kept-B'), findsOneWidget);
    expect(find.textContaining('Best of these'), findsOneWidget);
    expect(find.textContaining('Only spots with the same'), findsOneWidget);
    await app.tap(find.byTooltip('Remove spot A'));
    expect(keyed('terrain-kept-A'), findsNothing);
    expect(find.textContaining('Best of these'), findsNothing);
    await app.close();
  });

  testWidgets('holding the map moves the antenna', (tester) async {
    final app = await open(tester);
    await tester.longPressAt(
      tester.getCenter(find.byType(FlutterMap)) + const Offset(60, 40),
    );
    await app.settle();
    expect(find.text('Antenna at your radio’s position'), findsNothing);
    await app.tap(keyed('terrain-use-radio'));
    expect(find.text('Antenna at your radio’s position'), findsOneWidget);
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
      for (final key in ['terrain-estimate', 'terrain-keep', 'terrain-air']) {
        await tester.scrollUntilVisible(keyed(key), 150, scrollable: panel);
        await app.settle(2);
        if (key != 'terrain-air') await app.tap(keyed(key));
      }
      await app.settle();
      expect(tester.takeException(), isNull);
      await app.close();
    });
  }
}
