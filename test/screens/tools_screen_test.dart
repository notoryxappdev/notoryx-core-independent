// The Tools page lists every tool once, grouped, finds them by search, and
// greys out the ones that need a radio while none is connected.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

class _Idle extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('every tool has its own id and every section has a tool', () {
    final ids = [for (final t in allTools) t.id];
    expect(ids.toSet().length, ids.length);
    for (final section in ToolSection.values) {
      expect(
        allTools.any((t) => t.section == section),
        isTrue,
        reason: '$section',
      );
    }
  });

  test('search matches the title or the subtitle, ignoring case', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final journal = allTools.firstWhere((t) => t.id == 'node-journal');
    expect(journal.matches(en, ''), isTrue);
    expect(journal.matches(en, 'journal'), isTrue);
    expect(journal.matches(en, 'behaviour'), isTrue); // in the subtitle
    expect(journal.matches(en, 'zzz'), isFalse);
  });

  test('regions and the repeater update are listed', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final regions = allTools.firstWhere((t) => t.id == 'my-regions');
    final update = allTools.firstWhere((t) => t.id == 'repeater-update');
    expect(regions.matches(en, 'my regions'), isTrue);
    expect(regions.needsRadio, isFalse);
    expect(update.matches(en, 'update a repeater'), isTrue);
    expect(update.matches(en, 'firmware'), isTrue); // in the subtitle
    expect(update.needsRadio, isTrue);
  });

  testWidgets('searches, and greys out radio tools with no radio', (
    tester,
  ) async {
    final db = MeshDatabase.inMemory();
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
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_Idle.new),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const ToolsScreen(),
        ),
      ),
    );
    await settle();

    expect(find.text('All tools'), findsOneWidget);
    expect(find.text('Messages'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('tools-search')),
      'repeater test',
    );
    await settle();
    final tile = tester.widget<ListTile>(
      find.byKey(const ValueKey('tool-repeater-test')),
    );
    expect(tile.enabled, isFalse);
    expect(find.text('Connect a radio to use this'), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-node-journal')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('tools-search')),
      'journal',
    );
    await settle();
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('tool-node-journal')))
          .enabled,
      isTrue,
    );

    // Tools tied to a firmware version stay out with no radio to ask.
    await tester.enterText(
      find.byKey(const ValueKey('tools-search')),
      'command line',
    );
    await settle();
    expect(find.byKey(const ValueKey('tool-command-line')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('tools-search')),
      'frequency hopping',
    );
    await settle();
    expect(find.byKey(const ValueKey('tool-fhss')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('tools-search')), 'zzz');
    await settle();
    expect(find.text('No tools match'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });
}
