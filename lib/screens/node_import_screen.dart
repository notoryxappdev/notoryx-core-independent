import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/node_import.dart';
import '../l10n/l10n.dart';

/// Reads nodes from a file or the clipboard, says what it found, and adds
/// them to the nodes heard nearby once the person agrees.
class NodeImportScreen extends ConsumerStatefulWidget {
  const NodeImportScreen({super.key});

  @override
  ConsumerState<NodeImportScreen> createState() => _NodeImportScreenState();
}

class _NodeImportScreenState extends ConsumerState<NodeImportScreen> {
  bool _busy = false;
  String? _said;
  ({NodesRead read, NodeImportPlan plan, String radioKey})? _found;

  Future<void> _read(Future<NodeImportResult?> Function() source) async {
    final l10n = context.l10n;
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null) return;
    setState(() {
      _busy = true;
      _said = null;
      _found = null;
    });
    String? said;
    ({NodesRead read, NodeImportPlan plan, String radioKey})? found;
    try {
      switch (await source()) {
        case final NodesRead read:
          final store = ref.read(storeProvider);
          final plan = planNodeImport(
            read.nodes,
            radioKey: radioKey,
            contactKeys: {
              for (final c in await store.watchContacts(radioKey).first)
                c.publicKey.toLowerCase(),
            },
            known: await store.watchDiscovered(radioKey).first,
          );
          found = (read: read, plan: plan, radioKey: radioKey);
        case NodesNotRead(:final problem):
          said = switch (problem) {
            NodeImportProblem.tooBig => l10n.nodeioTooBig,
            NodeImportProblem.unknownFormat => l10n.nodeioUnknown,
            NodeImportProblem.broken => l10n.placesImportBroken,
            NodeImportProblem.nothingFound => l10n.nodeioNothing,
          };
        case null:
          break;
      }
    } on Object {
      said = l10n.placesImportBroken;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _said = said;
      _found = found;
    });
  }

  Future<NodeImportResult?> _file() async {
    final Uint8List? bytes = await ref.read(nodeFilePickerProvider)();
    return bytes == null ? null : readNodeBytes(bytes);
  }

  Future<NodeImportResult?> _clipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    return readNodesAway(text);
  }

  Future<void> _add() async {
    final found = _found;
    if (found == null) return;
    final l10n = context.l10n;
    setState(() => _busy = true);
    String said;
    try {
      final done = await applyNodeImport(
        ref.read(storeProvider),
        found.radioKey,
        found.read.nodes,
      );
      said = l10n.nodeioDone(done.added, done.updated);
    } on Object {
      said = l10n.notSaved;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = null;
      _said = said;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ready = ref.watch(radioKeyProvider) != null && !_busy;
    final found = _found;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.nodeioImportTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.nodeioImportIntro),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('nodeio-file'),
                onPressed: ready ? () => _read(_file) : null,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(l10n.nodeioFromFile),
              ),
              OutlinedButton.icon(
                key: const ValueKey('nodeio-clipboard'),
                onPressed: ready ? () => _read(_clipboard) : null,
                icon: const Icon(Icons.content_paste),
                label: Text(l10n.nodeioFromClipboard),
              ),
            ],
          ),
          if (ref.watch(radioKeyProvider) == null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(l10n.connectToTheRadioFirst),
            ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: LinearProgressIndicator(),
            ),
          if (_said case final text?)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Semantics(liveRegion: true, child: Text(text)),
            ),
          if (found != null)
            _Found(
              read: found.read,
              plan: found.plan,
              onAdd: _busy || found.plan.rows.isEmpty ? null : _add,
            ),
        ],
      ),
    );
  }
}

/// What the import would do, before it does it.
class _Found extends StatelessWidget {
  const _Found({required this.read, required this.plan, required this.onAdd});

  final NodesRead read;
  final NodeImportPlan plan;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final missing = plan.unproven.length - plan.wrong;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.nodeioNew(plan.added)),
          Text(l10n.nodeioUpdated(plan.updated)),
          Text(l10n.nodeioSame(plan.unchanged)),
          Text(l10n.nodeioOnRadio(plan.onRadio)),
          if (read.unreadable > 0) Text(l10n.nodeioUnreadable(read.unreadable)),
          if (read.leftOut > 0)
            Text(l10n.nodeioLeftOut(read.leftOut, maxNodeImportRows)),
          if (missing > 0) _Warning(l10n.nodeioUnverified(missing)),
          if (plan.wrong > 0) _Warning(l10n.nodeioWrong(plan.wrong)),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('nodeio-add'),
            onPressed: onAdd,
            child: Text(l10n.nodeioAdd),
          ),
        ],
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.gpp_maybe_outlined, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
