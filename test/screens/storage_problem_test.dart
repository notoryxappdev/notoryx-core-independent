import 'dart:async';

import 'package:drift/drift.dart' show LazyDatabase, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/storage_check.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/storage_problem.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  MeshDatabase database({required bool broken}) => MeshDatabase(
    LazyDatabase(() async {
      if (broken) throw const DbKeyUnavailable('keystore says no');
      return NativeDatabase.memory();
    }),
  );

  test('only missing keys count as the storage problem', () async {
    for (final broken in [true, false]) {
      final app = ProviderContainer(
        overrides: [
          databaseProvider.overrideWith((ref) => database(broken: broken)),
        ],
      );
      final problem = await app.read(storageProblemProvider.future);
      expect(problem?.reason, broken ? 'keystore says no' : null);
      app.dispose();
    }
  });

  testWidgets('a page explains it, and trying again starts the app over', (
    tester,
  ) async {
    DbKeyUnavailable? problem = const DbKeyUnavailable('keystore says no');
    await tester.pumpWidget(
      AppRoot(
        child: ProviderScope(
          overrides: [
            storageProblemProvider.overrideWith((ref) async => problem),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: StorageGate(child: Text('the app')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsNothing);
    expect(find.textContaining('Nothing has been deleted'), findsOneWidget);
    expect(
      find.textContaining('can’t send messages or an SOS'),
      findsOneWidget,
    );
    expect(find.text('keystore says no'), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('storage-details')),
      100,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('storage-details')));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('keystore says no'), 100);

    problem = null;
    await tester.ensureVisible(find.byKey(const ValueKey('storage-try-again')));
    await tester.tap(find.byKey(const ValueKey('storage-try-again')));
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsOneWidget);
  });

  test('a database that gives up is noticed', () async {
    final db = database(broken: false);
    final app = ProviderContainer(
      overrides: [databaseProvider.overrideWith((ref) => db)],
    );
    final given = app.read(databaseGivenUpProvider.future);
    expect(app.read(databaseGivenUpProvider).hasValue, isFalse);
    await db.giveUp();
    expect(await given, isTrue);
    app.dispose();
  });

  testWidgets('then the app starts over', (tester) async {
    final starts = <Completer<bool>>[];
    await tester.pumpWidget(
      AppRoot(
        child: ProviderScope(
          overrides: [
            storageProblemProvider.overrideWith((ref) async => null),
            databaseGivenUpProvider.overrideWith((ref) {
              starts.add(Completer());
              return starts.last.future;
            }),
          ],
          child: const MaterialApp(home: StorageGate(child: Text('the app'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(starts, hasLength(1));
    starts.single.complete(true);
    await tester.pumpAndSettle();
    expect(starts, hasLength(2));
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('starting over leaves no page of the old app open', (
    tester,
  ) async {
    // As in the app: a page keeps its place by this key.
    final pages = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      AppRoot(
        child: MaterialApp(navigatorKey: pages, home: const Text('home')),
      ),
    );
    unawaited(
      pages.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('an old chat')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('an old chat'), findsOneWidget);
    AppRoot.startOver(tester.element(find.text('an old chat')));
    await tester.pumpAndSettle();
    expect(find.text('an old chat'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('starting over needs a second tap and the phone’s owner', (
    tester,
  ) async {
    DbKeyUnavailable? problem = const DbKeyUnavailable.missing();
    var answer = AuthResult.failed;
    var asides = 0;
    await tester.pumpWidget(
      AppRoot(
        child: ProviderScope(
          overrides: [
            storageProblemProvider.overrideWith((ref) async => problem),
            appAuthenticatorProvider.overrideWithValue(() async => answer),
            setChatsAsideProvider.overrideWithValue(() async {
              asides++;
              problem = null;
            }),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: StorageGate(child: Text('the app')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String name) async {
      final button = find.byKey(ValueKey(name));
      await tester.scrollUntilVisible(button, 100);
      await tester.pump();
      await tester.ensureVisible(button);
      await tester.pump();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tap('storage-start-over');
    expect(asides, 0);
    await tap('storage-start-over-no');
    expect(find.byKey(const ValueKey('storage-start-over-yes')), findsNothing);

    await tap('storage-start-over');
    await tap('storage-start-over-yes');
    expect(asides, 0);
    expect(find.text('the app'), findsNothing);

    answer = AuthResult.success;
    await tap('storage-start-over-yes');
    expect(asides, 1);
    expect(find.text('the app'), findsOneWidget);
  });
}
