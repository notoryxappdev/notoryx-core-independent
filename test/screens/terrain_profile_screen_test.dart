import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/elevation.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/terrain_profile_screen.dart';

import '../support/fake_elevation.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<void> open(WidgetTester tester, ElevationFetch fetch) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          elevationFetchProvider.overrideWithValue(fetch),
          elevationWaitProvider.overrideWithValue((_) async {}),
        ],
        child: const MaterialApp(
          home: TerrainProfileScreen(
            from: LatLng(40, -74),
            to: LatLng(40.05, -74),
            name: 'Hill',
          ),
        ),
      ),
    );
  }

  testWidgets('shows the chart, legend and a verdict after checking', (
    tester,
  ) async {
    await open(tester, flatGround);
    expect(find.text('Terrain to Hill'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    await tester.tap(find.text('Check terrain'));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileLegend), findsOneWidget);
    expect(find.text('Fresnel zone'), findsOneWidget);
    expect(find.byType(FresnelVerdictRow), findsOneWidget);
    expect(find.textContaining('Fresnel zone'), findsWidgets);
  });

  testWidgets('says so when heights can’t be fetched', (tester) async {
    await open(tester, noInternet);
    await tester.tap(find.text('Check terrain'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Couldn’t get ground heights'), findsOneWidget);
    expect(find.byType(ProfileLegend), findsNothing);
  });
}
