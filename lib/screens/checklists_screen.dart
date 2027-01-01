import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/sharing.dart' show shareSheetProvider;
import '../widgets/share_button.dart';
import '../app/checklists.dart';
import '../l10n/l10n.dart';

/// The person's checklists. Tapping one starts a run through it, or goes
/// back to the run that's still open.
class ChecklistsScreen extends ConsumerStatefulWidget {
  const ChecklistsScreen({super.key});

  @override
  ConsumerState<ChecklistsScreen> createState() => _ChecklistsScreenState();
}

class _ChecklistsScreenState extends ConsumerState<ChecklistsScreen> {
  bool _askedForStarters = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_askedForStarters) return;
    _askedForStarters = true;
    // In the language the person sees right now.
    final l10n = context.l10n;
    ref
        .read(checklistEditorProvider)
        .addStartersOnce(() => starterChecklists(l10n));
  }

  /// Whether a list is being opened, so a second tap doesn't start a
  /// second run of it.
  bool _opening = false;

  Future<void> _open(Checklist list) async {
    if (_opening) return;
    _opening = true;
    try {
      final navigator = Navigator.of(context);
      final run = await ref.read(checklistEditorProvider).startOrResume(list);
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => ChecklistRunScreen(runId: run.id),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  void _edit(Checklist? list) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => ChecklistEditScreen(editing: list)),
  );

  Future<void> _export(Checklist list, [ShareFrom? share]) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final saved = await handOver(
        share,
        ref.read(checklistFileSaverProvider),
        checklistFileName(list.name),
        Uint8List.fromList(utf8.encode(checklistJson(list))),
      );
      if (saved == null) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(saved ? l10n.checklistFileSaved : l10n.notSaved),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed(e))));
    }
  }

  Future<void> _import() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final editor = ref.read(checklistEditorProvider);
    String said;
    try {
      final text = await ref.read(checklistFilePickerProvider)();
      if (text == null) return;
      final list = readChecklistJson(text);
      if (list == null) {
        said = l10n.checklistImportBad;
      } else {
        await editor.saveList(list);
        said = l10n.checklistImported;
      }
    } on ChecklistProblem catch (problem) {
      said = problem == ChecklistProblem.full
          ? l10n.checklistListsFull
          : l10n.checklistImportBad;
    } on Object {
      said = l10n.checklistImportBad;
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _delete(Checklist list) async {
    final editor = ref.read(checklistEditorProvider);
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(context.l10n.checklistDeleteTitle),
        content: Text(context.l10n.checklistDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    if (sure == true) await editor.removeList(list.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lists = ref.watch(checklistsProvider).value ?? const <Checklist>[];
    final runs = ref.watch(checklistRunsProvider).value ?? const [];
    final open = {
      for (final run in runs)
        if (!run.finished) run.listId: run,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.checklistTitle),
        actions: [
          IconButton(
            key: const ValueKey('checklist-history'),
            tooltip: l10n.checklistHistory,
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ChecklistHistoryScreen(),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('checklist-import'),
            tooltip: l10n.checklistImport,
            icon: const Icon(Icons.file_download_outlined),
            onPressed: _import,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('checklist-new'),
        onPressed: lists.length >= maxChecklists ? null : () => _edit(null),
        icon: const Icon(Icons.add),
        label: Text(l10n.checklistNew),
      ),
      body: lists.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.checklistNoLists, textAlign: TextAlign.center),
              ),
            )
          : ListView.builder(
              // Room for the button that floats over the end of the list.
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: lists.length,
              itemBuilder: (context, i) {
                final list = lists[i];
                final run = open[list.id];
                return ListTile(
                  key: ValueKey('checklist-${list.id}'),
                  leading: Icon(
                    run == null ? Icons.checklist : Icons.pending_actions,
                  ),
                  title: Text(list.name),
                  subtitle: Text(
                    run == null
                        ? l10n.checklistItems(list.items.length)
                        : l10n.checklistInProgress(run.done, run.items.length),
                  ),
                  onTap: () => _open(list),
                  trailing: PopupMenuButton<String>(
                    key: ValueKey('checklist-menu-${list.id}'),
                    tooltip: l10n.more,
                    onSelected: (choice) => switch (choice) {
                      'edit' => _edit(list),
                      'export' => _export(list),
                      'share' => _export(list, ShareFrom.of(context, ref)),
                      _ => _delete(list),
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text(l10n.checklistEdit),
                      ),
                      PopupMenuItem(
                        value: 'export',
                        child: Text(l10n.checklistExport),
                      ),
                      if (ref.read(shareSheetProvider).exists)
                        PopupMenuItem(
                          value: 'share',
                          child: Text(l10n.gshrShare),
                        ),
                      PopupMenuItem(value: 'delete', child: Text(l10n.delete)),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

/// A new list, or changes to one: its name and its items in order.
class ChecklistEditScreen extends ConsumerStatefulWidget {
  const ChecklistEditScreen({this.editing, super.key});

  /// The list being changed; null for a new one.
  final Checklist? editing;

  @override
  ConsumerState<ChecklistEditScreen> createState() => _ChecklistEditState();
}

class _ChecklistEditState extends ConsumerState<ChecklistEditScreen> {
  late final _name = TextEditingController(text: widget.editing?.name ?? '');
  final _newItem = TextEditingController();
  late final List<String> _items = [...?widget.editing?.items];
  String? _nameError;

  @override
  void dispose() {
    _name.dispose();
    _newItem.dispose();
    super.dispose();
  }

  bool get _full => _items.length >= maxChecklistItems;

  void _add() {
    final text = _newItem.text.trim();
    if (text.isEmpty || _full) return;
    setState(() {
      _items.add(text);
      _newItem.clear();
    });
  }

  Future<void> _editItem(int index) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _ItemDialog(text: _items[index]),
    );
    if (text == null || !mounted) return;
    setState(() => _items[index] = text);
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // Whatever is still in the box counts as an item too.
    _add();
    try {
      await ref
          .read(checklistEditorProvider)
          .saveList(
            Checklist(id: widget.editing?.id, name: _name.text, items: _items),
          );
      navigator.pop();
    } on ChecklistProblem catch (problem) {
      if (problem == ChecklistProblem.noName) {
        setState(() => _nameError = l10n.checklistNameMissing);
      } else {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.checklistListsFull)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.editing == null ? l10n.checklistNew : l10n.checklistEdit,
        ),
        actions: [
          TextButton(
            key: const ValueKey('checklist-save'),
            onPressed: _save,
            child: Text(l10n.save),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: TextField(
              key: const ValueKey('checklist-name'),
              controller: _name,
              maxLength: maxChecklistName,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: l10n.name,
                errorText: _nameError,
              ),
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: _items.length,
              onReorderItem: (from, to) => setState(() {
                final item = _items.removeAt(from);
                _items.insert(to, item);
              }),
              itemBuilder: (context, i) => ListTile(
                key: ValueKey('checklist-item-$i-${_items[i]}'),
                title: Text(_items[i]),
                onTap: () => _editItem(i),
                leading: IconButton(
                  tooltip: l10n.delete,
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => setState(() => _items.removeAt(i)),
                ),
                trailing: ReorderableDragStartListener(
                  index: i,
                  child: const SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.drag_handle),
                  ),
                ),
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 8,
                  end: 8,
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('checklist-new-item'),
                      controller: _newItem,
                      enabled: !_full,
                      maxLength: maxChecklistItemLength,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: _full
                            ? l10n.checklistItemsFull
                            : l10n.checklistAddItem,
                      ),
                      onSubmitted: (_) => _add(),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('checklist-add-item'),
                    tooltip: l10n.checklistAddItem,
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: _full ? null : _add,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Changes one item's text. Gives null when backed out of.
class _ItemDialog extends StatefulWidget {
  const _ItemDialog({required this.text});

  final String text;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.checklistEditItem),
    content: TextField(
      key: const ValueKey('checklist-item-field'),
      controller: _text,
      autofocus: true,
      maxLength: maxChecklistItemLength,
      maxLines: null,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      TextButton(
        onPressed: () {
          final text = _text.text.trim();
          if (text.isNotEmpty) Navigator.of(context).pop(text);
        },
        child: Text(context.l10n.save),
      ),
    ],
  );
}

/// One run through a list: tick items, add a note, finish. A finished run
/// can only be read, copied and saved.
class ChecklistRunScreen extends ConsumerStatefulWidget {
  const ChecklistRunScreen({required this.runId, super.key});

  final String runId;

  @override
  ConsumerState<ChecklistRunScreen> createState() => _ChecklistRunState();
}

class _ChecklistRunState extends ConsumerState<ChecklistRunScreen> {
  final _note = TextEditingController();
  bool _noteLoaded = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _finish(ChecklistRun run) async {
    final editor = ref.read(checklistEditorProvider);
    final left = run.items.length - run.done;
    if (left > 0) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(context.l10n.checklistFinishTitle),
          content: Text(context.l10n.checklistFinishBody(left)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(context.l10n.cancel),
            ),
            TextButton(
              key: const ValueKey('checklist-finish-anyway'),
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(context.l10n.checklistFinish),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    await editor.setNote(run.id, _note.text);
    await editor.finish(run.id);
  }

  Future<void> _copy(ChecklistRun run) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    await Clipboard.setData(ClipboardData(text: checklistRunText(run, l10n)));
    messenger.showSnackBar(SnackBar(content: Text(l10n.copied(run.name))));
  }

  Future<void> _saveFile(ChecklistRun run, [ShareFrom? share]) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final saved = await handOver(
        share,
        ref.read(checklistFileSaverProvider),
        checklistFileName(
          '${run.name}-${checklistTime(run.startedAt).substring(0, 10)}',
        ),
        Uint8List.fromList(utf8.encode(checklistRunJson(run))),
      );
      if (saved == null) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(saved ? l10n.checklistFileSaved : l10n.notSaved),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final runs = ref.watch(checklistRunsProvider).value;
    final run = runs?.where((r) => r.id == widget.runId).firstOrNull;
    if (run == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.checklistTitle)));
    }
    if (!_noteLoaded) {
      _noteLoaded = true;
      _note.text = run.note;
    }
    final editor = ref.read(checklistEditorProvider);
    final total = run.items.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(run.name),
        actions: [
          if (run.finished) ...[
            IconButton(
              key: const ValueKey('checklist-run-copy'),
              tooltip: l10n.copyText,
              icon: const Icon(Icons.copy),
              onPressed: () => _copy(run),
            ),
            IconButton(
              key: const ValueKey('checklist-run-save'),
              tooltip: l10n.checklistSaveFile,
              icon: const Icon(Icons.save_alt),
              onPressed: () => _saveFile(run),
            ),
            ShareIconButton(
              key: const ValueKey('checklist-run-share'),
              onShare: (from) => _saveFile(run, from),
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.checklistProgress(run.done, total)),
                const SizedBox(height: 6),
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: total == 0 ? 0 : run.done / total,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    l10n.checklistStarted(checklistTime(run.startedAt)),
                    if (run.finishedAt case final at?)
                      l10n.checklistFinished(checklistTime(at)),
                  ].join('\n'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: total + 1,
              itemBuilder: (context, i) {
                if (i == total) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: run.finished
                        ? (run.note.isEmpty
                              ? const SizedBox.shrink()
                              : Text('${l10n.checklistNote}: ${run.note}'))
                        : TextField(
                            key: const ValueKey('checklist-run-note'),
                            controller: _note,
                            maxLength: maxChecklistNote,
                            minLines: 2,
                            maxLines: 5,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              labelText: l10n.checklistNote,
                              border: const OutlineInputBorder(),
                            ),
                            onChanged: (text) => editor.setNote(run.id, text),
                          ),
                  );
                }
                final item = run.items[i];
                return CheckboxListTile(
                  key: ValueKey('checklist-run-item-$i'),
                  value: item.done,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(item.text),
                  subtitle: item.tickedAt == null
                      ? null
                      : Text(checklistTime(item.tickedAt!)),
                  onChanged: run.finished
                      ? null
                      : (ticked) => editor.setTicked(
                          run.id,
                          i,
                          ticked: ticked ?? false,
                        ),
                );
              },
            ),
          ),
          if (!run.finished)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('checklist-finish'),
                    onPressed: () => _finish(run),
                    child: Text(l10n.checklistFinish),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The finished runs, the newest first.
class ChecklistHistoryScreen extends ConsumerWidget {
  const ChecklistHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final finished = [
      for (final run in ref.watch(checklistRunsProvider).value ?? const [])
        if (run.finished) run,
    ]..sort((a, b) => b.finishedAt!.compareTo(a.finishedAt!));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.checklistHistory)),
      body: finished.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.checklistNoHistory,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: finished.length,
              itemBuilder: (context, i) {
                final run = finished[i];
                return ListTile(
                  key: ValueKey('checklist-past-${run.id}'),
                  leading: const Icon(Icons.task_alt),
                  title: Text(run.name),
                  subtitle: Text(
                    [
                      l10n.checklistFinished(checklistTime(run.finishedAt!)),
                      l10n.checklistProgress(run.done, run.items.length),
                    ].join('\n'),
                  ),
                  isThreeLine: true,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ChecklistRunScreen(runId: run.id),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
