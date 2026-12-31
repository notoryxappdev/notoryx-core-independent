import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_changes.dart';
import 'package:notoryx_core/screens/alerts_screen.dart';
import 'package:notoryx_core/screens/repeater_changes_screen.dart';

import '../support/connected_app.dart';

final _now = DateTime.utc(2026, 12, 31, 12);

void main() {
  testWidgets('settings are kept, and the list can be cleared', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const RepeaterChangesScreen(),
      clock: () => _now,
      before: (app) => app.store.saveSetting(
        RepeaterWatchState.settingFor(app.radioKey),
        const RepeaterWatchState(started: true, near: ['ab'])
            .noting(
              RepeaterChange(
                kind: RepeaterChangeKind.near,
                key: 'ab',
                name: 'Creek Relay',
                at: _now.subtract(const Duration(hours: 3)),
              ),
            )
            .noting(
              RepeaterChange(
                kind: RepeaterChangeKind.quiet,
                key: 'cd',
                name: 'Ridge Relay',
                at: _now.subtract(const Duration(hours: 2)),
                silence: const Duration(hours: 25),
              ),
            )
            .encode(),
      ),
    );
    expect(find.text('Ridge Relay is quiet'), findsOneWidget);
    expect(find.text('New repeater nearby: Creek Relay'), findsOneWidget);
    expect(find.textContaining('2 h ago'), findsOneWidget);
    expect(find.textContaining('24 hours'), findsOneWidget);

    await app.tap(find.text('Favourite repeater is quiet'));
    await app.tap(find.text('48 hours'));
    await app.tap(find.byType(Switch));
    final settings = await app.run(
      () async => RepeaterAlertSettings.decode(
        await app.store.setting(RepeaterAlertSettings.key),
      ),
    );
    expect((settings.quietHours, settings.newNearby), (48, true));

    await app.tap(find.byTooltip('Clear the alerts'));
    await app.tap(find.text('Cancel'));
    expect(find.text('Ridge Relay is quiet'), findsOneWidget);
    await app.tap(find.byTooltip('Clear the alerts'));
    await app.tap(find.text('Clear'));
    expect(find.text('No alerts yet.'), findsOneWidget);
    final left = await app.run(
      () async => RepeaterWatchState.decode(
        await app.store.setting(RepeaterWatchState.settingFor(app.radioKey)),
      ),
    );
    expect(left.near, ['ab'], reason: 'or it would alert again');
    await app.close();
  });

  testWidgets('it is reached from the alerts too', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const AlertsScreen(),
    );
    await app.scrollTo(find.text('Repeater changes'));
    await app.tap(find.text('Repeater changes'));
    expect(find.byType(RepeaterChangesScreen), findsOneWidget);
    await app.close();
  });
}
