/// Checklists kept on this phone: the lists, a run through one with the
/// time of each tick, and the files they're shared as. Needs no radio and
/// sends nothing over the mesh.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'language.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'safety.dart' show safetyClockProvider;

/// The most lists kept.
const maxChecklists = 50;

/// The most items one list has.
const maxChecklistItems = 100;

/// The longest an item's text can be.
const maxChecklistItemLength = 120;

/// The longest a list's name can be.
const maxChecklistName = 60;

/// The longest the note on a run can be.
const maxChecklistNote = 500;

/// How many runs are kept; the oldest go first.
const maxChecklistRuns = 300;

/// The name of the file format a list is shared in.
const checklistFormat = 'notoryx-checklist/1';

/// The name of the file format a finished run is shared in.
const checklistRunFormat = 'notoryx-checklist-run/1';

const _listsKey = 'checklists:lists';
const _runPrefix = 'checklists:run:';
const _startersKey = 'checklists:starters';

String _newId() => '${math.Random().nextInt(1 << 32)}';

String _cut(String text, int length) {
  final trimmed = text.trim();
  if (trimmed.length <= length) return trimmed;
  // By whole characters, so an emoji is never cut in half.
  return String.fromCharCodes(trimmed.runes.take(length)).trim();
}

List<String> _tidyItems(Iterable<Object?> items) => [
  for (final item in items)
    if (item is String && item.trim().isNotEmpty)
      _cut(item, maxChecklistItemLength),
].take(maxChecklistItems).toList();

/// A list of things to do or check.
final class Checklist {
  /// Tidies what it's given: texts are trimmed and cut to length, empty
  /// items are dropped and items past [maxChecklistItems] are left out.
  Checklist({required String name, required List<String> items, String? id})
    : id = id ?? _newId(),
      name = _cut(name, maxChecklistName),
      items = List.unmodifiable(_tidyItems(items));

  /// Stays the same when the list is edited.
  final String id;
  final String name;
  final List<String> items;

  Map<String, Object?> _toJson() => {'id': id, 'name': name, 'items': items};

  static Checklist? _fromJson(Object? json) {
    if (json case {
      'id': final String id,
      'name': final String name,
      'items': final List<Object?> items,
    }) {
      return Checklist(id: id, name: name, items: _tidyItems(items));
    }
    return null;
  }
}

/// One item in a run: its text as it was when the run started, and when it
/// was ticked.
final class RunItem {
  const RunItem(this.text, {this.tickedAt});

  final String text;

  /// Milliseconds since 1970 when it was ticked; null while it isn't.
  final int? tickedAt;

  bool get done => tickedAt != null;
}

/// One time through a list. It keeps its own copy of the list's name and
/// items, so editing or deleting the list later doesn't change it.
final class ChecklistRun {
  const ChecklistRun({
    required this.id,
    required this.listId,
    required this.name,
    required this.items,
    required this.startedAt,
    this.finishedAt,
    this.note = '',
  });

  final String id;

  /// The list it was started from.
  final String listId;
  final String name;
  final List<RunItem> items;

  /// Milliseconds since 1970.
  final int startedAt;

  /// Milliseconds since 1970; null while the run is still open.
  final int? finishedAt;
  final String note;

  bool get finished => finishedAt != null;

  /// How many items are ticked.
  int get done => items.where((i) => i.done).length;

  ChecklistRun _with({List<RunItem>? items, int? finishedAt, String? note}) =>
      ChecklistRun(
        id: id,
        listId: listId,
        name: name,
        items: items ?? this.items,
        startedAt: startedAt,
        finishedAt: finishedAt ?? this.finishedAt,
        note: note ?? this.note,
      );

  String _encode() => jsonEncode({
    'id': id,
    'list': listId,
    'name': name,
    'items': [
      for (final i in items) [i.text, i.tickedAt],
    ],
    'started': startedAt,
    'finished': finishedAt,
    'note': note,
  });

  static ChecklistRun? _decode(String raw) {
    Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (json case {
      'id': final String id,
      'list': final String listId,
      'name': final String name,
      'items': final List<Object?> items,
      'started': final int startedAt,
    }) {
      return ChecklistRun(
        id: id,
        listId: listId,
        name: name,
        items: [
          for (final item in items)
            if (item case [final String text, final int? tickedAt])
              RunItem(text, tickedAt: tickedAt),
        ],
        startedAt: startedAt,
        finishedAt: switch (json['finished']) {
          final int at => at,
          _ => null,
        },
        note: switch (json['note']) {
          final String note => note,
          _ => '',
        },
      );
    }
    return null;
  }
}

List<Checklist> _decodeLists(String? raw) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  return [
    if (stored is List)
      for (final entry in stored) ?Checklist._fromJson(entry),
  ];
}

/// The lists, in the order they were added.
final checklistsProvider = StreamProvider<List<Checklist>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(_listsKey)
        .map((settings) => _decodeLists(settings[''])),
  ),
);

/// Every run, open and finished, the newest first.
final checklistRunsProvider = StreamProvider<List<ChecklistRun>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(_runPrefix)
        .map(
          (settings) =>
              [for (final raw in settings.values) ?ChecklistRun._decode(raw)]
                ..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
        ),
  ),
);

/// Changes the lists and runs.
final checklistEditorProvider = Provider<ChecklistEditor>(
  (ref) => ChecklistEditor(
    ref.watch(storeProvider),
    () => ref.read(safetyClockProvider)(),
  ),
);

/// The two lists every phone starts with, in the person's language.
List<Checklist> starterChecklists(AppLocalizations l10n) => [
  Checklist(
    name: l10n.checklistTripName,
    items: [
      l10n.checklistTrip1,
      l10n.checklistTrip2,
      l10n.checklistTrip3,
      l10n.checklistTrip4,
      l10n.checklistTrip5,
      l10n.checklistTrip6,
    ],
  ),
  Checklist(
    name: l10n.checklistNodeName,
    items: [
      l10n.checklistNode1,
      l10n.checklistNode2,
      l10n.checklistNode3,
      l10n.checklistNode4,
      l10n.checklistNode5,
      l10n.checklistNode6,
    ],
  ),
];

/// Why a list couldn't be kept.
enum ChecklistProblem implements Exception {
  /// It has no name.
  noName,

  /// There are [maxChecklists] lists already.
  full,
}

/// Changes the lists and runs kept on this phone.
class ChecklistEditor {
  ChecklistEditor(this._store, this._now);

  final MeshStore _store;
  final DateTime Function() _now;

  int get _nowMs => _now().millisecondsSinceEpoch;

  Future<void> _changeLists(
    List<Checklist> Function(List<Checklist> lists) change,
  ) => _store.changeSetting(_listsKey, (raw) {
    final next = change(_decodeLists(raw));
    return next.isEmpty
        ? null
        : jsonEncode([for (final l in next) l._toJson()]);
  });

  /// The lists right now.
  Future<List<Checklist>> lists() async =>
      _decodeLists(await _store.setting(_listsKey));

  /// Every run right now, the newest first.
  Future<List<ChecklistRun>> runs() async {
    final settings = await _store.watchSettingsWithPrefix(_runPrefix).first;
    return [for (final raw in settings.values) ?ChecklistRun._decode(raw)]
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  /// One run, or null when it's gone.
  Future<ChecklistRun?> run(String id) async {
    final raw = await _store.setting('$_runPrefix$id');
    return raw == null ? null : ChecklistRun._decode(raw);
  }

  /// Adds what [starters] gives, unless this was done before. Deleted
  /// starter lists therefore stay deleted.
  Future<void> addStartersOnce(List<Checklist> Function() starters) async {
    if (await _store.setting(_startersKey) != null) return;
    await _store.saveSetting(_startersKey, '1');
    final added = starters();
    await _changeLists(
      (lists) => [...lists, ...added].take(maxChecklists).toList(),
    );
  }

  /// Keeps a new list, or replaces the one with the same id. Throws a
  /// [ChecklistProblem] when it has no name or there's no room.
  Future<void> saveList(Checklist list) {
    if (list.name.isEmpty) throw ChecklistProblem.noName;
    return _changeLists((lists) {
      if (lists.any((l) => l.id == list.id)) {
        return [for (final l in lists) l.id == list.id ? list : l];
      }
      if (lists.length >= maxChecklists) throw ChecklistProblem.full;
      return [...lists, list];
    });
  }

  /// Deletes a list and its unfinished run. Finished runs stay.
  Future<void> removeList(String id) async {
    await _changeLists(
      (lists) => [
        for (final l in lists)
          if (l.id != id) l,
      ],
    );
    for (final run in await runs()) {
      if (run.listId == id && !run.finished) {
        await _store.removeSetting('$_runPrefix${run.id}');
      }
    }
  }

  Future<void> _saveRun(ChecklistRun run) =>
      _store.saveSetting('$_runPrefix${run.id}', run._encode());

  Future<void> _changeRun(
    String id,
    ChecklistRun Function(ChecklistRun run) change,
  ) => _store.changeSetting('$_runPrefix$id', (raw) {
    final run = raw == null ? null : ChecklistRun._decode(raw);
    // A finished run is read only.
    if (run == null || run.finished) return raw;
    return change(run)._encode();
  });

  /// The open run of [list], or a new one when it has none. Old runs past
  /// [maxChecklistRuns] are dropped.
  Future<ChecklistRun> startOrResume(Checklist list) async {
    final all = await runs();
    for (final run in all) {
      if (run.listId == list.id && !run.finished) return run;
    }
    final run = ChecklistRun(
      id: _newId(),
      listId: list.id,
      name: list.name,
      items: [for (final text in list.items) RunItem(text)],
      startedAt: _nowMs,
    );
    await _saveRun(run);
    // [all] is newest first; the new run makes one more.
    for (final old in all.skip(maxChecklistRuns - 1)) {
      await _store.removeSetting('$_runPrefix${old.id}');
    }
    return run;
  }

  /// Ticks item [index] of a run, with the time, or clears its tick.
  Future<void> setTicked(String runId, int index, {required bool ticked}) =>
      _changeRun(
        runId,
        (run) => run._with(
          items: [
            for (final (i, item) in run.items.indexed)
              i == index
                  ? RunItem(item.text, tickedAt: ticked ? _nowMs : null)
                  : item,
          ],
        ),
      );

  /// Sets the note on a run.
  Future<void> setNote(String runId, String note) =>
      _changeRun(runId, (run) => run._with(note: _cut(note, maxChecklistNote)));

  /// Closes a run. After this it can only be read.
  Future<void> finish(String runId) =>
      _changeRun(runId, (run) => run._with(finishedAt: _nowMs));
}

/// 2026-12-30 14:05, which reads the same in every language.
String checklistTime(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);

/// A finished or open [run] as text a person can read anywhere.
String checklistRunText(ChecklistRun run, AppLocalizations l10n) => [
  run.name,
  l10n.checklistStarted(checklistTime(run.startedAt)),
  if (run.finishedAt case final at?) l10n.checklistFinished(checklistTime(at)),
  l10n.checklistProgress(run.done, run.items.length),
  '',
  for (final item in run.items)
    item.tickedAt == null
        ? '[ ] ${item.text}'
        : '[x] ${item.text} (${checklistTime(item.tickedAt!).substring(11)})',
  if (run.note.isNotEmpty) ...['', '${l10n.checklistNote}: ${run.note}'],
].join('\n');

String _iso(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

/// A [run] as a `notoryx-checklist-run/1` file. Times are UTC.
String checklistRunJson(ChecklistRun run) =>
    const JsonEncoder.withIndent(' ').convert({
      'format': checklistRunFormat,
      'name': run.name,
      'started': _iso(run.startedAt),
      'finished': run.finishedAt == null ? null : _iso(run.finishedAt!),
      'done': run.done,
      'total': run.items.length,
      'items': [
        for (final item in run.items)
          {
            'text': item.text,
            'done': item.done,
            'at': item.tickedAt == null ? null : _iso(item.tickedAt!),
          },
      ],
      'note': run.note,
    });

/// A [list] as a `notoryx-checklist/1` file, to hand to someone else.
String checklistJson(Checklist list) => const JsonEncoder.withIndent(
  ' ',
).convert({'format': checklistFormat, 'name': list.name, 'items': list.items});

/// The list in a `notoryx-checklist/1` file, as a new list of its own, or
/// null when [text] isn't one. Never throws.
Checklist? readChecklistJson(String text) {
  if (text.length > 1024 * 1024) return null;
  try {
    if (jsonDecode(text)
        case {
          'format': checklistFormat,
          'name': final String name,
          'items': final List<Object?> items,
        }
        when name.trim().isNotEmpty) {
      return Checklist(name: name, items: _tidyItems(items));
    }
  } on Object {
    return null;
  }
  return null;
}

/// A file name made from [name] that every phone and computer accepts.
String checklistFileName(String name) {
  final safe = name
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return '${safe.isEmpty ? 'checklist' : safe}.json';
}

/// Saves a checklist file. Gives whether it was saved. Tests replace this.
final checklistFileSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              await FilePicker.saveFile(
                fileName: name,
                bytes: bytes,
                dialogTitle: ref.read(appL10nProvider).pdevSaveFile,
              ) !=
              null,
    );

/// Asks for a checklist file and gives its text, or null if the person
/// backed out. Tests replace this.
final checklistFilePickerProvider = Provider<Future<String?> Function()>(
  (ref) => () async {
    final file = await FilePicker.pickFile(
      dialogTitle: ref.read(appL10nProvider).pdevChooseFile,
    );
    if (file == null) return null;
    // Far bigger than any list; the reader turns it down.
    if ((await file.length() ?? 0) > 1024 * 1024) return '';
    return utf8.decode(await file.readAsBytes(), allowMalformed: true);
  },
);
