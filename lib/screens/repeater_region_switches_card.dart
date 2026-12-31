import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/repeater_command_line.dart';
import '../app/repeater_region_list.dart';
import '../app/repeater_settings_form.dart' show repeaterSaveGapProvider;
import '../app/risky_commands.dart';
import '../l10n/l10n.dart';
import 'command_result_lines.dart';

/// The regions on a repeater, each with a switch for passing its floods
/// on. For admins: reads the list over the command line and sends only
/// the switches that moved, then saves.
class RepeaterRegionSwitchesCard extends ConsumerStatefulWidget {
  const RepeaterRegionSwitchesCard({required this.publicKey, super.key});

  /// The repeater's public key in hex.
  final String publicKey;

  @override
  ConsumerState<RepeaterRegionSwitchesCard> createState() =>
      _RepeaterRegionSwitchesCardState();
}

class _RepeaterRegionSwitchesCardState
    extends ConsumerState<RepeaterRegionSwitchesCard>
    with AutomaticKeepAliveClientMixin {
  bool _busy = false;
  String? _note;

  /// The list as the repeater holds it.
  RepeaterRegionList? _read;

  /// The list with the switches as the person left them.
  List<RepeaterRegion> _shown = const [];
  List<CommandLineResult> _lines = const [];
  bool _saveFailed = false;
  bool _heldBack = false;

  @override
  bool get wantKeepAlive => true;

  Future<void> _load() async {
    final l10n = context.l10n;
    final line = ref.read(repeaterCommandLineProvider(widget.publicKey));
    if (line == null) {
      setState(() => _note = l10n.connectToTheRadioFirst);
      return;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    final result = await readRepeaterRegions(
      line,
      gap: ref.read(repeaterSaveGapProvider),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      switch (result) {
        case RegionReadDone(:final list):
          _read = list;
          _shown = list.regions;
          _lines = const [];
          _saveFailed = false;
          _heldBack = false;
        case RegionReadRefused(:final reply):
          _note = l10n.rgnAdminRefused(reply.trim());
        case RegionReadFailed(:final sent):
          _note = sent ? l10n.rgnLineNoReply : l10n.theRadioCouldNotSendIt;
      }
    });
  }

  Future<void> _apply() async {
    final l10n = context.l10n;
    final read = _read;
    final line = ref.read(repeaterCommandLineProvider(widget.publicKey));
    if (read == null) return;
    if (line == null) {
      setState(() => _note = l10n.connectToTheRadioFirst);
      return;
    }
    final changes = regionChangeCommands(read.regions, _shown);
    if (changes.isEmpty) return;
    if (changes.any(isDestructiveCommand)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.rgnNoRegionOffTitle),
          content: Text(l10n.rgnNoRegionOffBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              key: const ValueKey('region-star-off-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.rgnNoRegionOffConfirm),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() {
      _busy = true;
      _note = null;
      _lines = const [];
      _saveFailed = false;
      _heldBack = false;
    });
    final result = await applyRegionChanges(
      line,
      changes,
      gap: ref.read(repeaterSaveGapProvider),
      onProgress: (soFar) {
        if (mounted) setState(() => _lines = soFar);
      },
    );
    if (!mounted) return;
    // What the repeater took is now what it holds.
    final took = {
      for (final l in result.lines)
        if (l.outcome == CommandOutcome.ok) l.command,
    };
    final now = [
      for (final r in read.regions)
        took.contains(regionFloodCommand(r.name, allow: !r.allowed))
            ? r.copyWith(allowed: !r.allowed)
            : r,
    ];
    setState(() {
      _busy = false;
      _lines = result.lines;
      _read = (regions: now, incomplete: read.incomplete);
      _heldBack = regionRunHeldBack(result.lines);
      _saveFailed = result.changed > 0 && !result.saved && !_heldBack;
    });
  }

  void _flip(RepeaterRegion region, bool on) => setState(() {
    _shown = [
      for (final r in _shown)
        r.name == region.name ? r.copyWith(allowed: on) : r,
    ];
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // Watched so the line, and its ear for replies, lives as long as
    // this page does.
    ref.watch(repeaterCommandLineProvider(widget.publicKey));
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final read = _read;
    final changes = read == null
        ? const <String>[]
        : regionChangeCommands(read.regions, _shown);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.rgnAdminTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(l10n.rgnAdminHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (_busy) const LinearProgressIndicator(),
            if (_note case final note?)
              Semantics(liveRegion: true, child: Text(note)),
            if (read != null) ...[
              if (read.incomplete)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    l10n.rgnAdminIncomplete,
                    key: const ValueKey('region-admin-incomplete'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              for (final r in _shown)
                SwitchListTile(
                  key: ValueKey('region-switch-${r.name}'),
                  contentPadding: EdgeInsetsDirectional.only(
                    start: 12.0 * r.depth.clamp(0, 6),
                  ),
                  title: Text(r.isNoRegion ? l10n.rgnAdminNoRegion : r.name),
                  subtitle: r.home ? Text(l10n.rgnAdminHome) : null,
                  value: r.allowed,
                  onChanged: _busy ? null : (on) => _flip(r, on),
                ),
              const SizedBox(height: 8),
              if (_lines.isNotEmpty) CommandResultLines(lines: _lines),
              if (_heldBack)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.rgnHeldBack,
                      key: const ValueKey('region-held-back'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              if (_saveFailed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.rgnAdminSaveFailed,
                      key: const ValueKey('region-admin-save-failed'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  key: const ValueKey('region-admin-read'),
                  onPressed: _busy ? null : _load,
                  child: Text(l10n.rgnAdminRead),
                ),
                if (read != null)
                  FilledButton(
                    key: const ValueKey('region-admin-apply'),
                    onPressed: _busy || changes.isEmpty ? null : _apply,
                    child: Text(l10n.apply),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
