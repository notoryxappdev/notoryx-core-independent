// The switch for opt-in network stats: off until tapped, and it says what
// is sent before anyone turns it on.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/network_stats_sharing.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/network_stats_tile.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets('off by default, says what is sent, and saves the choice', (
    tester,
  ) async {
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    // The database answers on real time, outside the test's fake clock.
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const Scaffold(body: NetworkStatsShareTile()),
        ),
      ),
    );
    await settle();

    SwitchListTile tile() => tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('share-network-stats')),
    );
    expect(find.text('Share network stats'), findsOneWidget);
    expect(tile().value, isFalse);
    final says = (tile().subtitle! as Text).data!;
    for (final part in [
      'meshmayhem.org',
      'packets your radio heard',
      'Never messages, names or locations',
      'Off by default',
      'IP address',
    ]) {
      expect(says, contains(part));
    }

    await tester.tap(find.byType(Switch));
    await settle();
    expect(tile().value, isTrue);
    expect(
      await tester.runAsync(() => store.setting(networkStatsShareSetting)),
      '1',
    );

    await tester.tap(find.byType(Switch));
    await settle();
    expect(tile().value, isFalse);
    expect(
      await tester.runAsync(() => store.setting(networkStatsShareSetting)),
      isNull,
    );

    // Let the switch stop watching the database on both clocks before
    // closing it, or the close waits on work that can't run.
    await tester.pumpWidget(const SizedBox());
    await settle();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });
}
