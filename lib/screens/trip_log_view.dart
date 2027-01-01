import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../widgets/share_button.dart';
import '../app/trip.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/notice.dart';
import 'background_layer.dart';
import 'trip_hub_screen.dart' show tripTime;
import '../widgets/light_tap.dart';
import '../widgets/empty_note.dart';

/// A radio's trip log: what was sent, heard and noted, the newest first,
/// with a search, a filter, and ways to add a note, export and delete.
class TripLogView extends ConsumerStatefulWidget {
  const TripLogView({super.key, required this.radioKey});

  final String radioKey;

  @override
  ConsumerState<TripLogView> createState() => _TripLogViewState();
}

class _TripLogViewState extends ConsumerState<TripLogView> {
  final _search = TextEditingController();
  TripLogFilter _filter = TripLogFilter.all;

  TripController get _trip => ref.read(tripControllerProvider(widget.radioKey));

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _addNote() async {
    final l10n = context.l10n;
    // Taken before anything is waited for: finding the position can take a
    // while, and the note has to be kept even when the page was left.
    final trip = _trip;
    final findPosition = ref.read(tripPositionProvider);
    final note = await showDialog<_Note>(
      context: context,
      builder: (context) => const _NoteDialog(),
    );
    if (note == null) return;
    LatLng? position;
    if (note.withPosition) {
      position = await findPosition();
      if (position == null && mounted) {
        showNotice(context, l10n.tripNoNotePosition);
      }
    }
    await trip.addNote(note.text, deadZone: note.deadZone, position: position);
  }

  Future<void> _export([ShareFrom? share]) async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(context.l10n.tripExportTitle),
        content: Text(context.l10n.tripExportBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              share == null ? context.l10n.tripExport : context.l10n.gshrShare,
            ),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      final json = await _trip.export();
      final saved = await handOver(
        share,
        ref.read(tripFileSaverProvider),
        'trip-log.json',
        Uint8List.fromList(utf8.encode(json)),
      );
      if ((saved ?? false) && mounted) {
        showNotice(context, l10n.tripExportSaved);
      }
    } on Object catch (e) {
      if (mounted) showNotice(context, l10n.exportFailed('$e'));
    }
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(context.l10n.tripDeleteLogTitle),
        content: Text(context.l10n.tripDeleteLogBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    if (sure == true) await _trip.clearLog();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final all = ref.watch(tripLogProvider(widget.radioKey)).value;
    final shown = findTripLog(all ?? const [], _search.text, _filter, l10n);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, 0),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText: l10n.search,
            ),
          ),
        ),
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
            children: [
              for (final filter in TripLogFilter.values)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: Gap.sm),
                  child: Center(
                    child: ChoiceChip(
                      key: ValueKey('trip-filter-${filter.name}'),
                      label: Text(filter.label(l10n)),
                      selected: _filter == filter,
                      onSelected: ticked(
                        (_) => setState(() => _filter = filter),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(
              spacing: Gap.sm,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('trip-add-note'),
                  icon: const Icon(Icons.note_add_outlined),
                  label: Text(l10n.tripAddNote),
                  onPressed: _addNote,
                ),
                OutlinedButton.icon(
                  key: const ValueKey('trip-export'),
                  icon: const Icon(Icons.save_alt),
                  label: Text(l10n.tripExport),
                  onPressed: all == null || all.isEmpty ? null : _export,
                ),
                ShareButton(
                  key: const ValueKey('trip-share'),
                  onShare: all == null || all.isEmpty ? null : _export,
                ),
                OutlinedButton.icon(
                  key: const ValueKey('trip-delete-log'),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: Text(l10n.tripDeleteLog),
                  onPressed: all == null || all.isEmpty ? null : _delete,
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: all != null && shown.isEmpty
              ? EmptyNote(
                  icon: all.isEmpty
                      ? Icons.menu_book_outlined
                      : Icons.search_off,
                  title: all.isEmpty ? l10n.tripLogEmpty : l10n.tripLogNoMatch,
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(top: Gap.sm, bottom: Gap.xl),
                  itemCount: shown.length,
                  itemBuilder: (context, i) => _LogTile(shown[i]),
                ),
        ),
      ],
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile(this.entry);

  final TripLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final position = entry.position;
    final who = entry.who;
    return GlassCard(
      child: ListTile(
        leading: Icon(switch (entry.kind) {
          TripLogKind.sent => Icons.north_east_rounded,
          TripLogKind.received => Icons.south_west_rounded,
          TripLogKind.note => Icons.sticky_note_2_outlined,
          TripLogKind.deadZone => Icons.signal_cellular_off_rounded,
          TripLogKind.radioOn => Icons.bluetooth_connected_rounded,
          TripLogKind.radioOff => Icons.bluetooth_disabled_rounded,
          TripLogKind.missed => Icons.alarm_off_rounded,
          TripLogKind.started => Icons.play_arrow_rounded,
          TripLogKind.ended => Icons.flag_outlined,
        }, color: entry.kind == TripLogKind.missed ? p.alert : p.muted),
        title: Text(
          who == null ? entry.kind.label(l10n) : l10n.tripLogFrom(who),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (entry.text.isNotEmpty) Text(entry.text),
            if (position != null)
              Text(
                '${position.latitude.toStringAsFixed(5)}, '
                '${position.longitude.toStringAsFixed(5)}',
              ),
            Text(
              tripTime(context, entry.at),
              style: TextStyle(color: p.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the note dialog gives back.
typedef _Note = ({String text, bool withPosition, bool deadZone});

/// Asks for a note, whether to add the position, and whether the place is
/// a dead zone.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog();

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _text = TextEditingController();
  bool _withPosition = false;
  bool _deadZone = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // A dead zone can be marked without a word; a note needs some.
    final canSave = _deadZone || _text.text.trim().isNotEmpty;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.tripAddNote),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('trip-note-text'),
            controller: _text,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            maxLength: maxTripNoteLength,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: l10n.tripLogNote),
          ),
          SwitchListTile(
            key: const ValueKey('trip-note-position'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.tripNotePosition),
            value: _withPosition,
            onChanged: (on) => setState(() => _withPosition = on),
          ),
          SwitchListTile(
            key: const ValueKey('trip-note-dead-zone'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.tripLogDeadZone),
            subtitle: Text(l10n.tripNoteDeadZoneHint),
            value: _deadZone,
            // A dead zone is a place, so it takes the position along.
            onChanged: (on) => setState(() {
              _deadZone = on;
              if (on) _withPosition = true;
            }),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: canSave
              ? () => Navigator.pop<_Note>(context, (
                  text: _text.text,
                  withPosition: _withPosition,
                  deadZone: _deadZone,
                ))
              : null,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
