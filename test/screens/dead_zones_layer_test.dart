import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/trip.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/dead_zones_layer.dart';

void main() {
  Future<void> open(WidgetTester tester, List<TripDeadZone> zones) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [tripDeadZonesProvider.overrideWithValue(zones)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: FlutterMap(
                options: const MapOptions(
                  initialCenter: LatLng(46.5, 8.25),
                  initialZoom: 12,
                ),
                children: const [DeadZonesLayer()],
              ),
            ),
          ),
        ),
      );

  testWidgets('a dead zone is marked, and a tap shows its note', (
    tester,
  ) async {
    await open(tester, [
      (
        position: const LatLng(46.5, 8.25),
        text: 'No signal in the gorge',
        at: DateTime(2026, 12, 30, 9, 15),
      ),
    ]);
    await tester.pump();
    expect(find.bySemanticsLabel('Dead zone'), findsOneWidget);
    expect(find.byIcon(Icons.signal_cellular_off), findsOneWidget);

    await tester.tap(find.byIcon(Icons.signal_cellular_off));
    await tester.pumpAndSettle();
    expect(find.text('No signal in the gorge'), findsOneWidget);
    expect(find.text('46.50000, 8.25000'), findsOneWidget);
  });

  testWidgets('with none, the layer draws nothing', (tester) async {
    await open(tester, const []);
    await tester.pump();
    expect(find.byType(MarkerLayer), findsNothing);
  });
}
