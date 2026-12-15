// The Get started list: folded to one line, opens to its steps, counts what
// is done, and stays hidden once hidden.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/getting_started.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/getting_started_card.dart';

class _Idle extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('reads stored steps and skips unknown names', () {
    expect(parseStartSteps(null), isEmpty);
    expect(parseStartSteps(''), isEmpty);
    expect(parseStartSteps('area, safety,later'), {
      StartStep.area,
      StartStep.safety,
    });
  });

  testWidgets('opens, counts ticked steps, and hides for good', (tester) async {
    final semantics = tester.ensureSemantics();
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    await tester.runAsync(
      () => store.saveSetting('getting_started_done', 'safety,tools'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_Idle.new),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const Scaffold(
            body: SingleChildScrollView(child: GettingStartedCard()),
          ),
        ),
      ),
    );
    await settle();

    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('2 of 6 done'), findsOneWidget);
    expect(find.text('Connect your radio'), findsNothing); // folded

    await tester.tap(find.byKey(const ValueKey('getting-started-header')));
    await settle();
    expect(find.text('Connect your radio'), findsOneWidget);
    // Steps that change the radio wait for one.
    final area = tester.widget<ListTile>(
      find.byKey(const ValueKey('getting-started-area')),
    );
    expect(area.enabled, isFalse);
    // A done step says so in words, not only with a colour.
    expect(find.bySemanticsLabel(RegExp(r'\bDone\b')), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('getting-started-hide')));
    await settle();
    expect(find.byKey(const ValueKey('getting-started')), findsNothing);
    expect(
      await tester.runAsync(() => store.setting('getting_started_hidden')),
      '1',
    );

    await tester.pumpWidget(const SizedBox());
    await settle();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
    semantics.dispose();
  });
}
