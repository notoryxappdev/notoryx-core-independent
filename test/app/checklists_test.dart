// Checklists: the lists, the starter lists, runs with tick times, and the
// text and files they are shared as.
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/checklists.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late ProviderContainer container;
  late DateTime now;
  final en = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    db = MeshDatabase.inMemory();
    now = DateTime(2026, 12, 30, 14, 5);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        safetyClockProvider.overrideWithValue(() => now),
      ],
    );
    container.listen(checklistsProvider, (_, _) {});
    container.listen(checklistRunsProvider, (_, _) {});
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  ChecklistEditor edit() => container.read(checklistEditorProvider);

  Future<List<Checklist>> lists() async {
    await pumpEventQueue(times: 50);
    return container.read(checklistsProvider).requireValue;
  }

  Future<List<ChecklistRun>> runs() async {
    await pumpEventQueue(times: 50);
    return container.read(checklistRunsProvider).requireValue;
  }

  void tick([int minutes = 1]) => now = now.add(Duration(minutes: minutes));

  test('a list is tidied when it is made', () {
    final list = Checklist(
      name: '  ${'n' * 90} ',
      items: [
        ' Boots ',
        '',
        '   ',
        'x' * 200,
        for (var i = 0; i < 150; i++) 'Item $i',
      ],
    );
    expect(list.name.length, maxChecklistName);
    expect(list.items.length, maxChecklistItems);
    expect(list.items.first, 'Boots');
    expect(list.items[1].length, maxChecklistItemLength);
  });

  test('the two starter lists are added once, in the given language', () async {
    await edit().addStartersOnce(() => starterChecklists(en));
    var kept = await lists();
    expect(kept.map((l) => l.name), ['Before a trip', 'Putting up a node']);
    expect(kept[0].items.length, 6);
    expect(kept[1].items.length, 6);
    expect(kept[0].items.first, 'Power, and a spare battery');
    expect(kept[1].items.last, 'Location, photos and notes');

    // Deleted ones don't come back, and nothing is added twice.
    await edit().removeList(kept[0].id);
    await edit().addStartersOnce(() => starterChecklists(en));
    kept = await lists();
    expect(kept.map((l) => l.name), ['Putting up a node']);
    await edit().removeList(kept[0].id);
    await edit().addStartersOnce(() => starterChecklists(en));
    expect(await lists(), isEmpty);
  });

  test('starter lists are translated', () {
    final de = starterChecklists(lookupAppLocalizations(const Locale('de')));
    expect(de.first.name, isNot('Before a trip'));
    expect(de.first.items.length, 6);
    expect(de.last.items.length, 6);
  });

  test('lists can be added, changed and deleted, up to 50', () async {
    final list = Checklist(name: 'Kit', items: ['Boots', 'Map']);
    await edit().saveList(list);
    await edit().saveList(
      Checklist(id: list.id, name: 'Kit bag', items: ['Map', 'Boots', 'Tea']),
    );
    var kept = await lists();
    expect(kept.single.name, 'Kit bag');
    expect(kept.single.items, ['Map', 'Boots', 'Tea']);

    expect(
      () => edit().saveList(Checklist(name: '  ', items: ['a'])),
      throwsA(ChecklistProblem.noName),
    );
    for (var i = 1; i < maxChecklists; i++) {
      await edit().saveList(Checklist(name: 'L$i', items: const []));
    }
    await expectLater(
      edit().saveList(Checklist(name: 'Too many', items: const [])),
      throwsA(ChecklistProblem.full),
    );
    // Changing one that's there still works when full.
    await edit().saveList(Checklist(id: list.id, name: 'Kit', items: ['Map']));
    kept = await lists();
    expect(kept.length, maxChecklists);
    expect(kept.first.name, 'Kit');
  });

  test('a run starts, resumes, stores tick times and finishes', () async {
    final list = Checklist(name: 'Kit', items: ['Boots', 'Map', 'Tea']);
    await edit().saveList(list);
    final run = await edit().startOrResume(list);
    expect(run.startedAt, now.millisecondsSinceEpoch);
    expect(run.items.map((i) => i.text), ['Boots', 'Map', 'Tea']);
    expect(run.done, 0);

    tick();
    await edit().setTicked(run.id, 0, ticked: true);
    final firstTick = now.millisecondsSinceEpoch;
    tick();
    await edit().setTicked(run.id, 2, ticked: true);
    await edit().setTicked(run.id, 2, ticked: false);
    await edit().setTicked(run.id, 1, ticked: true);
    await edit().setNote(run.id, '  ${'n' * 600}  ');

    // Opening the list again gives the same run, not a new one.
    final resumed = await edit().startOrResume(list);
    expect(resumed.id, run.id);
    expect(resumed.items.map((i) => i.tickedAt), [
      firstTick,
      now.millisecondsSinceEpoch,
      null,
    ]);
    expect(resumed.done, 2);
    expect(resumed.note.length, maxChecklistNote);
    expect((await runs()).length, 1);

    tick(10);
    await edit().finish(run.id);
    final finished = (await runs()).single;
    expect(finished.finished, isTrue);
    expect(finished.finishedAt, now.millisecondsSinceEpoch);

    // Finished runs are read only.
    await edit().setTicked(run.id, 2, ticked: true);
    await edit().setNote(run.id, 'changed');
    tick();
    await edit().finish(run.id);
    final after = (await runs()).single;
    expect(after.done, 2);
    expect(after.note.length, maxChecklistNote);
    expect(after.finishedAt, finished.finishedAt);

    // The next tap starts a fresh run.
    final next = await edit().startOrResume(list);
    expect(next.id, isNot(run.id));
    expect((await runs()).map((r) => r.id), [next.id, run.id]);
  });

  test('a finished run keeps its own copy of the list', () async {
    final list = Checklist(name: 'Kit', items: ['Boots', 'Map']);
    await edit().saveList(list);
    final run = await edit().startOrResume(list);
    await edit().finish(run.id);
    await edit().saveList(Checklist(id: list.id, name: 'Other', items: ['X']));
    await edit().removeList(list.id);
    final kept = (await runs()).single;
    expect(kept.name, 'Kit');
    expect(kept.items.map((i) => i.text), ['Boots', 'Map']);
  });

  test('deleting a list drops its open run only', () async {
    final a = Checklist(name: 'A', items: ['1']);
    final b = Checklist(name: 'B', items: ['1']);
    await edit().saveList(a);
    await edit().saveList(b);
    final done = await edit().startOrResume(a);
    await edit().finish(done.id);
    tick();
    final open = await edit().startOrResume(a);
    tick();
    final other = await edit().startOrResume(b);
    await edit().removeList(a.id);
    expect((await runs()).map((r) => r.id), [other.id, done.id]);
    expect(await edit().run(open.id), isNull);
  });

  test('only the newest 300 runs are kept', () async {
    final list = Checklist(name: 'Kit', items: ['Boots']);
    await edit().saveList(list);
    String? first;
    for (var i = 0; i < maxChecklistRuns + 3; i++) {
      final run = await edit().startOrResume(list);
      first ??= run.id;
      await edit().finish(run.id);
      tick();
    }
    final kept = await runs();
    expect(kept.length, maxChecklistRuns);
    expect(kept.any((r) => r.id == first), isFalse);
    // Newest first.
    expect(kept.first.startedAt, greaterThan(kept.last.startedAt));
  });

  test('a run reads as plain text', () async {
    final list = Checklist(name: 'Kit', items: ['Boots', 'Map']);
    await edit().saveList(list);
    final run = await edit().startOrResume(list);
    tick();
    await edit().setTicked(run.id, 0, ticked: true);
    await edit().setNote(run.id, 'Left the tea behind');
    tick(14);
    await edit().finish(run.id);
    expect(
      checklistRunText((await runs()).single, en),
      'Kit\n'
      'Started 2026-12-30 14:05\n'
      'Finished 2026-12-30 14:20\n'
      '1 of 2 done\n'
      '\n'
      '[x] Boots (14:06)\n'
      '[ ] Map\n'
      '\n'
      'Note: Left the tea behind',
    );
  });

  test('a run saves as a notoryx-checklist-run/1 file', () async {
    final list = Checklist(name: 'Kit "A"', items: ['Boots', 'Map']);
    await edit().saveList(list);
    final run = await edit().startOrResume(list);
    tick();
    await edit().setTicked(run.id, 1, ticked: true);
    final ticked = now;
    tick();
    await edit().finish(run.id);
    final json = jsonDecode(
      checklistRunJson((await runs()).single),
    ) as Map<String, Object?>;
    expect(json['format'], 'notoryx-checklist-run/1');
    expect(json['name'], 'Kit "A"');
    expect(
      json['started'],
      DateTime(2026, 12, 30, 14, 5).toUtc().toIso8601String(),
    );
    expect(json['finished'], now.toUtc().toIso8601String());
    expect(json['done'], 1);
    expect(json['total'], 2);
    expect(json['note'], '');
    expect(json['items'], [
      {'text': 'Boots', 'done': false, 'at': null},
      {'text': 'Map', 'done': true, 'at': ticked.toUtc().toIso8601String()},
    ]);
  });

  test('a list goes out as a notoryx-checklist/1 file and comes back', () {
    final list = Checklist(name: 'Kit & "bag"', items: ['Boots', 'Tea 😀']);
    final text = checklistJson(list);
    expect((jsonDecode(text) as Map)['format'], 'notoryx-checklist/1');
    final back = readChecklistJson(text)!;
    expect(back.name, list.name);
    expect(back.items, list.items);
    // It's a list of its own, not the same one again.
    expect(back.id, isNot(list.id));
  });

  test('files that are not a checklist are turned down, never a crash', () {
    expect(readChecklistJson(''), isNull);
    expect(readChecklistJson('{'), isNull);
    expect(readChecklistJson('[]'), isNull);
    expect(
      readChecklistJson('{"format":"other/1","name":"a","items":[]}'),
      isNull,
    );
    expect(
      readChecklistJson('{"format":"notoryx-checklist/1","items":[]}'),
      isNull,
    );
    expect(
      readChecklistJson(
        '{"format":"notoryx-checklist/1","name":" ","items":[]}',
      ),
      isNull,
    );
    expect(
      readChecklistJson(
        '{"format":"notoryx-checklist/1","name":"a","items":7}',
      ),
      isNull,
    );
    expect(
      readChecklistJson(
        '{"format":"notoryx-checklist-run/1","name":"a","items":[]}',
      ),
      isNull,
    );
    expect(readChecklistJson('x' * (1024 * 1024 + 1)), isNull);
    final odd = readChecklistJson(
      '{"format":"notoryx-checklist/1","name":"a","items":[1,null,"ok",{"a":1}]}',
    )!;
    expect(odd.items, ['ok']);
  });

  test('saved data that is damaged is ignored', () async {
    final store = MeshStore(db);
    await store.saveSetting('checklists:lists', 'nope');
    await store.saveSetting('checklists:run:1', '{"id":');
    await store.saveSetting('checklists:run:2', '{"id":"2"}');
    expect(await lists(), isEmpty);
    expect(await runs(), isEmpty);
  });

  test('file names are safe everywhere', () {
    expect(checklistFileName('Before a trip'), 'Before-a-trip.json');
    expect(checklistFileName('出发前'), 'checklist.json');
  });
}
