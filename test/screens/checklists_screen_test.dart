// Checklists on screen, with no radio: starter lists, own lists, a run from
// start to finish, the history, and sharing.
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/checklists.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/checklists_screen.dart';

class _NoRadio extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late DateTime now;
  final saved = <(String, String)>[];
  String? picked;

  setUp(() {
    now = DateTime(2026, 12, 30, 14, 5);
    saved.clear();
    picked = null;
  });

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    Future<void> Function(ChecklistEditor editor)? before,
  }) async {
    db = MeshDatabase.inMemory();
    if (before != null) {
      await tester.runAsync(
        () => before(ChecklistEditor(MeshStore(db), () => now)),
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_NoRadio.new),
          safetyClockProvider.overrideWithValue(() => now),
          checklistFileSaverProvider.overrideWithValue((name, bytes) async {
            saved.add((name, utf8.decode(bytes)));
            return true;
          }),
          checklistFilePickerProvider.overrideWithValue(() async => picked),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const ChecklistsScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 4);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester, 2);
    await tester.tap(finder);
    await settle(tester);
    // A page sliding in or out takes a little longer than that.
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> clearMessages(WidgetTester tester) async {
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .clearSnackBars();
    await settle(tester, 2);
  }

  Future<T> read<T>(
    WidgetTester tester,
    Future<T> Function(ChecklistEditor editor) work,
  ) async => (await tester.runAsync(
    () => work(ChecklistEditor(MeshStore(db), () => now)),
  )) as T;

  /// Marks the starter lists as added already, so a test has only its own.
  Future<void> noStarters(ChecklistEditor editor) =>
      editor.addStartersOnce(() => const []);

  testWidgets('starts with the two starter lists, which stay deleted', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Checklists'), findsOneWidget);
    expect(find.text('Before a trip'), findsOneWidget);
    expect(find.text('Putting up a node'), findsOneWidget);
    expect(find.text('Items: 6'), findsNWidgets(2));

    final trip = (await read(tester, (e) => e.lists())).first;
    await tap(tester, find.byKey(ValueKey('checklist-menu-${trip.id}')));
    await tap(tester, find.text('Delete'));
    expect(find.text('Delete this list?'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(find.text('Before a trip'), findsOneWidget);
    await tap(tester, find.byKey(ValueKey('checklist-menu-${trip.id}')));
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(find.text('Before a trip'), findsNothing);

    // Opening the page again doesn't bring it back.
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 2);
    final kept = await read(tester, (e) async {
      await e.addStartersOnce(
        () => starterChecklists(lookupAppLocalizations(const Locale('en'))),
      );
      return e.lists();
    });
    expect(kept.map((l) => l.name), ['Putting up a node']);
    await close(tester);
  });

  testWidgets('the starter lists are in the language on screen', (
    tester,
  ) async {
    await open(tester, locale: const Locale('de'), textScale: 2);
    expect(find.text('Checklisten'), findsOneWidget);
    expect(find.text('Vor einer Tour'), findsOneWidget);
    expect(find.text('Einen Knoten aufstellen'), findsOneWidget);
    final lists = await read(tester, (e) => e.lists());
    expect(lists.first.items.first, 'Strom und ein Ersatzakku');
    await tap(tester, find.text('Vor einer Tour'));
    expect(find.text('0 von 6 erledigt'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('makes a list, then edits, reorders and removes its items', (
    tester,
  ) async {
    await open(tester, before: noStarters);
    expect(find.text('No lists yet.'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('checklist-new')));
    await tap(tester, find.byKey(const ValueKey('checklist-save')));
    expect(find.text('Give the list a name.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('checklist-name')), 'Kit');
    for (final item in ['Boots', 'Map', 'Tea']) {
      await tester.enterText(
        find.byKey(const ValueKey('checklist-new-item')),
        item,
      );
      await tap(tester, find.byKey(const ValueKey('checklist-add-item')));
    }
    // Something still in the box is kept as well.
    await tester.enterText(
      find.byKey(const ValueKey('checklist-new-item')),
      'Stove',
    );
    await tap(tester, find.byKey(const ValueKey('checklist-save')));
    expect(find.text('Kit'), findsOneWidget);
    expect(find.text('Items: 4'), findsOneWidget);
    var list = (await read(tester, (e) => e.lists())).single;
    expect(list.items, ['Boots', 'Map', 'Tea', 'Stove']);

    await tap(tester, find.byKey(ValueKey('checklist-menu-${list.id}')));
    await tap(tester, find.text('Edit list'));
    // Change one, delete one, and move the last one to the top.
    await tap(tester, find.text('Map'));
    await tester.enterText(
      find.byKey(const ValueKey('checklist-item-field')),
      'Map and compass',
    );
    await tap(tester, find.text('Save').last);
    await tap(tester, find.byTooltip('Delete').first);
    final reorder = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    reorder.onReorderItem!(2, 0);
    await settle(tester, 2);
    await tap(tester, find.byKey(const ValueKey('checklist-save')));
    list = (await read(tester, (e) => e.lists())).single;
    expect(list.items, ['Stove', 'Map and compass', 'Tea']);
    await close(tester);
  });

  testWidgets('a run: tick, note, leave, resume, and finish', (tester) async {
    await open(
      tester,
      before: (e) async {
        await noStarters(e);
        await e.saveList(
          Checklist(name: 'Kit', items: ['Boots', 'Map', 'Tea']),
        );
      },
    );
    await tap(tester, find.text('Kit'));
    expect(find.text('0 of 3 done'), findsOneWidget);
    expect(find.text('Started 2026-12-30 14:05'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0,
    );

    now = DateTime(2026, 12, 30, 14, 6);
    await tap(tester, find.text('Boots'));
    expect(find.text('1 of 3 done'), findsOneWidget);
    expect(find.text('2026-12-30 14:06'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('checklist-run-note')),
      'Tea is at home',
    );
    await settle(tester);

    // Leave and come back: the same run, not a new one.
    await tester.pageBack();
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('In progress: 1 of 3'), findsOneWidget);
    await tap(tester, find.text('Kit'));
    expect(find.text('1 of 3 done'), findsOneWidget);
    expect(find.text('Tea is at home'), findsOneWidget);
    expect((await read(tester, (e) => e.runs())).length, 1);

    // A tick can be taken back.
    await tap(tester, find.text('Map'));
    expect(find.text('2 of 3 done'), findsOneWidget);
    await tap(tester, find.text('Map'));
    expect(find.text('1 of 3 done'), findsOneWidget);

    // Finishing with items left asks first.
    now = DateTime(2026, 12, 30, 14, 20);
    await tap(tester, find.byKey(const ValueKey('checklist-finish')));
    expect(find.text('Finish with items left?'), findsOneWidget);
    expect(find.text('Items not ticked: 2.'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(find.byKey(const ValueKey('checklist-finish')), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('checklist-finish')));
    await tap(tester, find.byKey(const ValueKey('checklist-finish-anyway')));

    // Read only from here on.
    expect(find.byKey(const ValueKey('checklist-finish')), findsNothing);
    expect(find.byKey(const ValueKey('checklist-run-note')), findsNothing);
    expect(
      find.text('Started 2026-12-30 14:05\nFinished 2026-12-30 14:20'),
      findsOneWidget,
    );
    expect(find.text('Note: Tea is at home'), findsOneWidget);
    await tester.tap(find.text('Map'));
    await settle(tester);
    expect(find.text('1 of 3 done'), findsOneWidget);
    final run = (await read(tester, (e) => e.runs())).single;
    expect(run.finished, isTrue);
    expect(run.done, 1);
    expect(run.note, 'Tea is at home');
    await close(tester);
  });

  testWidgets('finishing with everything ticked does not ask', (tester) async {
    await open(
      tester,
      before: (e) async {
        await noStarters(e);
        await e.saveList(Checklist(name: 'Kit', items: ['Boots']));
      },
    );
    await tap(tester, find.text('Kit'));
    await tap(tester, find.text('Boots'));
    await tap(tester, find.byKey(const ValueKey('checklist-finish')));
    expect(find.text('Finish with items left?'), findsNothing);
    expect(find.byKey(const ValueKey('checklist-run-copy')), findsOneWidget);
    await close(tester);
  });

  testWidgets('a finished run is in the history, and can be copied or saved', (
    tester,
  ) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await open(
      tester,
      before: (e) async {
        await noStarters(e);
        final list = Checklist(name: 'Kit', items: ['Boots', 'Map']);
        await e.saveList(list);
        final run = await e.startOrResume(list);
        now = DateTime(2026, 12, 30, 14, 6);
        await e.setTicked(run.id, 0, ticked: true);
        now = DateTime(2026, 12, 30, 14, 20);
        await e.finish(run.id);
        // The list changes afterwards; the run must not.
        await e.saveList(Checklist(id: list.id, name: 'Kit', items: ['Other']));
      },
    );
    expect(find.text('Items: 1'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('checklist-history')));
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Finished 2026-12-30 14:20\n1 of 2 done'), findsOneWidget);
    await tap(tester, find.text('Kit'));
    expect(find.text('Boots'), findsOneWidget);
    expect(find.text('Map'), findsOneWidget);
    expect(find.text('Other'), findsNothing);

    await tap(tester, find.byKey(const ValueKey('checklist-run-copy')));
    expect(copied.single, startsWith('Kit\nStarted 2026-12-30 14:05\n'));
    expect(copied.single, contains('[x] Boots (14:06)\n[ ] Map'));
    await clearMessages(tester);

    await tap(tester, find.byKey(const ValueKey('checklist-run-save')));
    expect(find.text('File saved.'), findsOneWidget);
    expect(saved.single.$1, 'Kit-2026-12-30.json');
    final json = jsonDecode(saved.single.$2) as Map<String, Object?>;
    expect(json['format'], 'notoryx-checklist-run/1');
    expect(json['done'], 1);
    expect(json['total'], 2);
    await close(tester);
  });

  testWidgets('the history says so when it is empty', (tester) async {
    await open(tester, before: noStarters);
    await tap(tester, find.byKey(const ValueKey('checklist-history')));
    expect(find.text('No finished runs yet.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a list is exported as a file and imported from one', (
    tester,
  ) async {
    await open(
      tester,
      before: (e) async {
        await noStarters(e);
        await e.saveList(Checklist(name: 'Kit', items: ['Boots', 'Map']));
      },
    );
    final list = (await read(tester, (e) => e.lists())).single;
    await tap(tester, find.byKey(ValueKey('checklist-menu-${list.id}')));
    await tap(tester, find.text('Export list'));
    expect(find.text('File saved.'), findsOneWidget);
    expect(saved.single.$1, 'Kit.json');
    expect(
      (jsonDecode(saved.single.$2) as Map)['format'],
      'notoryx-checklist/1',
    );
    await clearMessages(tester);

    picked =
        '{"format":"notoryx-checklist/1","name":"From a friend",'
        '"items":["Rope","Tape"]}';
    await tap(tester, find.byKey(const ValueKey('checklist-import')));
    expect(find.text('List added.'), findsOneWidget);
    expect(find.text('From a friend'), findsOneWidget);
    final lists = await read(tester, (e) => e.lists());
    expect(lists.last.items, ['Rope', 'Tape']);
    await clearMessages(tester);

    picked = '<gpx></gpx>';
    await tap(tester, find.byKey(const ValueKey('checklist-import')));
    expect(find.text('That is not a checklist file.'), findsOneWidget);
    expect((await read(tester, (e) => e.lists())).length, 2);
    await close(tester);
  });

  testWidgets('tapping a list twice starts one run, not two', (tester) async {
    await open(
      tester,
      before: (e) async {
        await noStarters(e);
        await e.saveList(Checklist(name: 'Kit', items: ['Boots', 'Map']));
      },
    );
    await tester.tap(find.text('Kit'));
    await tester.tap(find.text('Kit'), warnIfMissed: false);
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(find.text('0 of 2 done'), findsOneWidget);
    expect(await read(tester, (e) => e.runs()), hasLength(1));
    await close(tester);
  });
}
