// The Get started list: folded to one line, opens to its steps, counts what
// is done, and stays hidden once hidden.
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/getting_started.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart' show TextType;
import 'package:notoryx_core/screens/getting_started_card.dart';

import '../support/connected_app.dart';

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

  test('a radio named after its own key has no name yet', () {
    expect(isChosenName('1A2B3C4D', '1a2b3c4d5e6f'), isFalse);
    expect(isChosenName(' ', '1a2b3c4d5e6f'), isFalse);
    expect(isChosenName('Sam', '1a2b3c4d5e6f'), isTrue);
  });

  test('a tick made before the saved ones are read keeps them', () async {
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    await store.saveSetting('getting_started_done', 'safety');
    final c = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    await c.read(gettingStartedProvider.notifier).markDone(StartStep.area);
    expect(parseStartSteps(await store.setting('getting_started_done')), {
      StartStep.safety,
      StartStep.area,
    });
    c.dispose();
    await db.close();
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
    expect(find.text('2 of 7 done'), findsOneWidget);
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

  testWidgets('ticks what really happened, not what was opened', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const Scaffold(
        body: SingleChildScrollView(child: GettingStartedCard()),
      ),
    );
    Future<Set<StartStep>> kept() async => parseStartSteps(
      await app.run(() => app.store.setting('getting_started_done')),
    );
    // A radio is there, so that step is done and stays done.
    expect(await kept(), contains(StartStep.connect));
    expect(await kept(), isNot(contains(StartStep.message)));
    expect(await kept(), isNot(contains(StartStep.safety)));

    // Opening a page ticks nothing.
    await app.tap(find.byKey(const ValueKey('getting-started-header')));
    await app.tap(find.byKey(const ValueKey('getting-started-safety')));
    expect(await kept(), isNot(contains(StartStep.safety)));
    await app.close();
  });

  test('a message counts once the radio sent it', () async {
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    await db
        .into(db.radios)
        .insert(
          RadiosCompanion.insert(
            publicKey: 'aa',
            name: 'Ridge Relay',
            lastConnectedAt: 1,
          ),
        );
    Future<int> add(MessageStatus status, {bool outgoing = true}) => db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            radioKey: 'aa',
            thread: 'channel:0',
            outgoing: outgoing,
            body: 'hi',
            kind: MessageKind.channel,
            textType: Value(TextType.plain.value),
            sentAt: 1,
            storedAt: 1,
            status: status,
          ),
        );
    expect(await store.watchHasSent('aa').first, isFalse);
    await add(MessageStatus.failed);
    expect(await store.watchHasSent('aa').first, isFalse);
    await add(MessageStatus.sent);
    expect(await store.watchHasSent('aa').first, isTrue);
    expect(await store.watchHasSent('bb').first, isFalse);
    await db.close();
  });
}
