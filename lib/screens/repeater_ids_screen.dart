import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../app/connection.dart';
import '../app/key_maker.dart' show idStartAllowed;
import '../app/remembered_nodes.dart';
import '../app/repeater_ids.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/time_ago.dart';
import '../l10n/l10n.dart';
import 'key_maker_screen.dart';

/// Which repeater IDs of one, two or three bytes are in use around here,
/// which are shared, and which are free; a free one can be made into a key.
class RepeaterIdsScreen extends ConsumerStatefulWidget {
  const RepeaterIdsScreen({super.key});

  @override
  ConsumerState<RepeaterIdsScreen> createState() => _RepeaterIdsScreenState();
}

class _RepeaterIdsScreenState extends ConsumerState<RepeaterIdsScreen> {
  /// Rows shown under each heading; the look-up finds the rest.
  static const _rows = 30;

  /// Null until picked, which follows the radio's own setting.
  int? _picked;
  bool _everyone = false;
  String _query = '';

  /// The IDs on offer, and what they were picked for.
  List<String> _offered = const [];
  int _offeredBytes = 0;

  void _make(String start) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => KeyMakerScreen(start: start)));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final own = switch (ref.watch(connectionProvider)) {
      Connected(:final radio) => radio.device.pathHashBytes,
      _ => null,
    };
    final bytes = _picked ?? (own ?? 1).clamp(1, 3);
    final nodes = [
      for (final n in ref.watch(rememberedNodesProvider(radioKey)))
        if (_everyone || repeats(n.type)) n,
    ];
    final used = idsInUse(nodes, bytes);
    final shared = sharedIds(used);
    // A pick someone has taken since is dropped; new ones come on asking.
    if (_offeredBytes != bytes) {
      _offered = suggestIds(used, bytes);
      _offeredBytes = bytes;
    }
    final free = bytes == 1
        ? freeOneByteIds(used)
        : [
            for (final id in _offered)
              if (!used.containsKey(id)) id,
          ];
    final number = NumberFormat.decimalPattern(l10n.localeName);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.repeaterIDs)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.ridIntro),
          const SizedBox(height: 12),
          SegmentedButton<int>(
            segments: [
              for (var n = 1; n <= 3; n++)
                ButtonSegment(value: n, label: Text(l10n.ridBytes(n))),
            ],
            selected: {bytes},
            onSelectionChanged: (s) => setState(() => _picked = s.first),
          ),
          SwitchListTile(
            key: const ValueKey('rid-everyone'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.ridEveryone),
            value: _everyone,
            onChanged: (on) => setState(() => _everyone = on),
          ),
          Text(
            l10n.ridSummary(
              number.format(nodes.length),
              number.format(used.length),
              number.format(shared.length),
              number.format(freeIdCount(used, bytes)),
            ),
            key: const ValueKey('rid-summary'),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('rid-lookup'),
            decoration: InputDecoration(
              labelText: l10n.lookUpAnID,
              hintText: l10n.a7,
              helperText: l10n.ridLookupHelp,
            ),
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
              LengthLimitingTextInputFormatter(6),
            ],
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 12),
          if (cleanIdQuery(_query) case final query? when query.isNotEmpty)
            _LookUp(
              query: query,
              matches: nodesStarting(nodes, query),
              rows: _rows,
              onMake: _make,
            ),
          const SizedBox(height: 16),
          Text(l10n.ridShared, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          if (shared.isEmpty)
            Text(l10n.ridNoneShared)
          else
            for (final MapEntry(key: id, value: users) in shared.take(_rows))
              _IdRow(
                id: id,
                title: [for (final n in users) n.name].join(', '),
                note: l10n.ridSharedBy(users.length),
              ),
          if (shared.length > _rows) Text(l10n.ridMore(shared.length - _rows)),
          const Divider(height: 32),
          Text(l10n.ridFree, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(l10n.ridFreeNote),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final id in free)
                ActionChip(
                  key: ValueKey('rid-free-$id'),
                  label: Text(id),
                  tooltip: l10n.ridMakeFor(id),
                  onPressed: () => _make(id),
                ),
            ],
          ),
          if (bytes > 1)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('rid-more'),
                onPressed: () =>
                    setState(() => _offered = suggestIds(used, bytes)),
                icon: const Icon(Icons.casino_outlined),
                label: Text(l10n.ridMoreSuggestions),
              ),
            ),
          const Divider(height: 32),
          Text(l10n.ridOnlyHeard, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Whether an ID is free, and who has it if not.
class _LookUp extends ConsumerWidget {
  const _LookUp({
    required this.query,
    required this.matches,
    required this.rows,
    required this.onMake,
  });

  final String query;
  final List<RememberedNode> matches;
  final int rows;
  final ValueChanged<String> onMake;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final now = ref.read(safetyClockProvider)();
    final whole = query.length.isEven;
    final allowed =
        !whole || idStartAllowed(int.parse(query.substring(0, 2), radix: 16));
    final (icon, text) = !allowed
        ? (Icons.block, l10n.ridReserved)
        : matches.isEmpty
        ? (Icons.check_circle_outline, l10n.isFree(query))
        : (Icons.people_outline, l10n.ridUsedBy(query, matches.length));
    return Column(
      key: const ValueKey('rid-answer'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              icon,
              color: matches.isEmpty && allowed
                  ? scheme.primary
                  : scheme.tertiary,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(text)),
          ],
        ),
        for (final n in matches.take(rows))
          _IdRow(
            id: n.publicKey.substring(0, 6).toUpperCase(),
            title: n.name,
            note: timeAgo(
              (n.heardAt?.millisecondsSinceEpoch ?? 0) ~/ 1000,
              now,
              l10n,
            ),
          ),
        if (matches.length > rows) Text(l10n.ridMore(matches.length - rows)),
        if (allowed && whole)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('rid-make'),
              onPressed: () => onMake(query),
              icon: const Icon(Icons.key),
              label: Text(l10n.ridMakeFor(query)),
            ),
          ),
      ],
    );
  }
}

class _IdRow extends StatelessWidget {
  const _IdRow({required this.id, required this.title, required this.note});

  final String id;
  final String title;
  final String note;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Text(id, style: Theme.of(context).textTheme.titleMedium),
    title: Text(title, maxLines: 3, overflow: TextOverflow.ellipsis),
    subtitle: Text(note),
  );
}
