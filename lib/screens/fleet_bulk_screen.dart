import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/fleet.dart';
import '../app/fleet_bulk.dart';
import '../app/fleet_poll.dart';
import '../app/fleet_radio.dart';
import '../app/remote_busy.dart';
import '../app/safety.dart';
import '../l10n/l10n.dart';
import '../widgets/core_nav_bar.dart';
import 'fleet_cards.dart';

/// What a setting does, in the app's language.
String fleetSettingLabel(FleetSetting setting, AppLocalizations l10n) =>
    switch (setting) {
      FleetSetting.advertInterval => l10n.fleetSetAdvert,
      FleetSetting.floodAdvertInterval => l10n.fleetSetFloodAdvert,
      FleetSetting.floodMax => l10n.fleetSetFloodMax,
      FleetSetting.txDelay => l10n.fleetSetTxDelay,
      FleetSetting.directTxDelay => l10n.fleetSetDirectTxDelay,
      FleetSetting.rxDelay => l10n.fleetSetRxDelay,
      FleetSetting.airtimeFactor => l10n.fleetSetAf,
      FleetSetting.repeat => l10n.fleetSetRepeat,
      FleetSetting.allowReadOnly => l10n.fleetSetReadOnly,
    };

/// The values a setting takes, in words; null for an on or off setting.
String? fleetSettingRange(FleetSetting setting, AppLocalizations l10n) =>
    switch (setting) {
      FleetSetting.advertInterval => l10n.fleetRangeZeroOr('60', '240'),
      FleetSetting.floodAdvertInterval => l10n.fleetRangeZeroOr('3', '168'),
      FleetSetting.floodMax => l10n.fleetRangeBetween('0', '64'),
      FleetSetting.txDelay ||
      FleetSetting.directTxDelay => l10n.fleetRangeBetween('0', '2'),
      FleetSetting.rxDelay ||
      FleetSetting.airtimeFactor => l10n.fleetRangeAtLeast('0'),
      FleetSetting.repeat || FleetSetting.allowReadOnly => null,
    };

/// Changes one setting on many of the person's repeaters, with a look at
/// what each has now before anything is sent.
class FleetBulkScreen extends ConsumerStatefulWidget {
  const FleetBulkScreen({super.key});

  @override
  ConsumerState<FleetBulkScreen> createState() => _FleetBulkScreenState();
}

class _FleetBulkScreenState extends ConsumerState<FleetBulkScreen> {
  final _value = TextEditingController();

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  /// The list in the order it's worked through: by name.
  List<FleetRepeater> _fleet() => sortFleet(
    ref.read(fleetProvider).value ?? const [],
    FleetSort.name,
    ref.read(safetyClockProvider)(),
  );

  Future<void> _send(FleetBulkState state) async {
    final l10n = context.l10n;
    final value = state.value;
    if (value == null) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.fleetBulkSend(state.toSend)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.fleetBulkConfirmBody),
            const SizedBox(height: 8),
            SelectableText(
              state.setting.setCommand(value),
              key: const ValueKey('fleet-bulk-command'),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('fleet-bulk-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.send),
          ),
        ],
      ),
    );
    if (sure == true) await ref.read(fleetBulkProvider.notifier).send();
  }

  /// Asks before a run is left: that ends it, and its results go.
  Future<void> _leave() async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.fleetBulkLeaveTitle),
        content: Text(l10n.fleetBulkLeaveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('fleet-bulk-leave'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.fleetBulkLeave),
          ),
        ],
      ),
    );
    if (sure == true && mounted && (route?.isCurrent ?? false)) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state = ref.watch(fleetBulkProvider);
    final bulk = ref.read(fleetBulkProvider.notifier);
    final polling = ref.watch(fleetPollProvider).running;
    // Its own run holds the radio too, and needs no word about it.
    final taken = ref.watch(remoteBusyProvider) && !state.busy;
    // Nothing can start with no radio, or while something else is asking.
    final connected =
        ref.watch(fleetRadioProvider) != null && !polling && !taken;
    ref.watch(fleetProvider);
    final fleet = _fleet();
    final ticked = fleet.where((r) => !state.unticked.contains(r.key)).length;
    final range = fleetSettingRange(state.setting, l10n);
    final choosing =
        state.phase == FleetBulkPhase.choosing ||
        state.phase == FleetBulkPhase.reading;
    final handled = state.phase == FleetBulkPhase.reading
        ? state.rows.where((r) => r.wasRead).length
        : state.rows.where((r) => r.outcome != null).length;
    return PopScope<Object?>(
      canPop: !state.busy,
      onPopInvokedWithResult: (left, _) {
        if (!left) _leave();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.fleetBulkTitle)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              key: const ValueKey('fleet-bulk-list'),
              padding: EdgeInsets.fromLTRB(16, 8, 16, roomUnderList(context)),
              children: [
                Text(l10n.fleetBulkIntro),
                if (!connected)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      polling
                          ? l10n.fleetBusy
                          : taken
                          ? l10n.fleetRadioBusy
                          : l10n.connectToTheRadioFirst,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                const SizedBox(height: 16),
                DropdownButtonFormField<FleetSetting>(
                  key: const ValueKey('fleet-bulk-setting'),
                  initialValue: state.setting,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: l10n.fleetBulkSetting),
                  onChanged: state.busy
                      ? null
                      : (s) {
                          if (s == null) return;
                          _value.clear();
                          bulk.chooseSetting(s);
                        },
                  items: [
                    for (final s in FleetSetting.values)
                      DropdownMenuItem(
                        value: s,
                        child: Text(s.wire, overflow: TextOverflow.fade),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 12),
                  child: Text(
                    fleetSettingLabel(state.setting, l10n),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (state.setting.isToggle)
                  Row(
                    children: [
                      Expanded(child: Text(l10n.fleetBulkValue)),
                      SegmentedButton<String>(
                        key: const ValueKey('fleet-bulk-toggle'),
                        segments: [
                          ButtonSegment(value: 'on', label: Text(l10n.fleetOn)),
                          ButtonSegment(
                            value: 'off',
                            label: Text(l10n.fleetOff),
                          ),
                        ],
                        selected: {state.value ?? 'on'},
                        onSelectionChanged: state.busy
                            ? null
                            : (v) => bulk.setInput(v.first),
                      ),
                    ],
                  )
                else
                  TextField(
                    key: const ValueKey('fleet-bulk-value'),
                    controller: _value,
                    enabled: !state.busy,
                    keyboardType: TextInputType.numberWithOptions(
                      decimal: state.setting.isDecimal,
                    ),
                    onChanged: bulk.setInput,
                    decoration: InputDecoration(
                      labelText: l10n.fleetBulkValue,
                      helperText: range,
                      helperMaxLines: 2,
                      errorMaxLines: 3,
                      errorText:
                          state.input.trim().isEmpty || state.value != null
                          ? null
                          : '${l10n.fleetBulkBadValue} ${range ?? ''}'.trim(),
                    ),
                  ),
                const SizedBox(height: 16),
                if (choosing) ...[
                  Text(l10n.fleetBulkWhich, style: theme.textTheme.titleSmall),
                  for (final r in fleet)
                    CheckboxListTile(
                      key: ValueKey('fleet-bulk-tick-${r.key}'),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(r.label),
                      subtitle: switch (_rowLines(state, r.key, l10n)) {
                        null => null,
                        final lines => Text(lines),
                      },
                      value: !state.unticked.contains(r.key),
                      onChanged: state.busy
                          ? null
                          : (on) => bulk.tick(r.key, on: on ?? false),
                    ),
                  const SizedBox(height: 8),
                  if (state.phase == FleetBulkPhase.reading)
                    _Progress(
                      text: l10n.fleetPolling(
                        (handled + 1).clamp(1, state.rows.length),
                        state.rows.length,
                      ),
                      done: handled,
                      total: state.rows.length,
                      stopping: state.stopping,
                      onStop: bulk.stop,
                    )
                  else
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.icon(
                        key: const ValueKey('fleet-bulk-read'),
                        icon: const Icon(Icons.download_outlined),
                        label: Text(l10n.fleetBulkRead),
                        onPressed:
                            connected && state.value != null && ticked > 0
                            ? () async {
                                final messenger = ScaffoldMessenger.of(context);
                                await bulk.read(fleet);
                                if (!mounted) return;
                                final now = ref.read(fleetBulkProvider);
                                if (now.phase == FleetBulkPhase.choosing) {
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(l10n.fleetBulkStopped),
                                    ),
                                  );
                                }
                              }
                            : null,
                      ),
                    ),
                ] else ...[
                  Text(
                    state.phase == FleetBulkPhase.preview
                        ? l10n.fleetBulkPreview
                        : l10n.fleetBulkResults,
                    style: theme.textTheme.titleSmall,
                  ),
                  for (final row in state.rows)
                    ListTile(
                      key: ValueKey('fleet-bulk-row-${row.key}'),
                      contentPadding: EdgeInsets.zero,
                      leading: _RowIcon(
                        row: row,
                        busy: state.current == row.key,
                      ),
                      title: Text(row.name),
                      subtitle: switch (_rowLines(state, row.key, l10n)) {
                        null => null,
                        final lines => Text(lines),
                      },
                    ),
                  const SizedBox(height: 8),
                  if (state.phase == FleetBulkPhase.preview) ...[
                    if (state.toSend == 0) Text(l10n.fleetBulkNothing),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.icon(
                        key: const ValueKey('fleet-bulk-send'),
                        icon: const Icon(Icons.send),
                        label: Text(l10n.fleetBulkSend(state.toSend)),
                        onPressed: connected && state.toSend > 0
                            ? () => _send(state)
                            : null,
                      ),
                    ),
                  ],
                  if (state.phase == FleetBulkPhase.sending)
                    _Progress(
                      text: l10n.fleetBulkSendingProgress(
                        handled.clamp(0, state.rows.length),
                        state.rows.length,
                      ),
                      done: handled,
                      total: state.rows.length,
                      stopping: state.stopping,
                      onStop: bulk.stop,
                    ),
                  if (state.phase == FleetBulkPhase.done)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (state.failed > 0)
                          FilledButton.tonalIcon(
                            key: const ValueKey('fleet-bulk-retry'),
                            icon: const Icon(Icons.refresh),
                            label: Text(l10n.fleetBulkRetry),
                            onPressed: connected ? bulk.retryFailed : null,
                          ),
                        if (state.undoable > 0)
                          OutlinedButton.icon(
                            key: const ValueKey('fleet-bulk-undo'),
                            icon: const Icon(Icons.undo),
                            label: Text(l10n.undo),
                            onPressed: connected ? bulk.undo : null,
                          ),
                      ],
                    ),
                  if (state.phase == FleetBulkPhase.done && state.undoable > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        l10n.fleetBulkUndoNote,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What is known about one repeater at this point of the change, a line
  /// for each thing.
  String? _rowLines(FleetBulkState state, String key, AppLocalizations l10n) {
    final row = state.rows.where((r) => r.key == key).firstOrNull;
    if (row == null) return null;
    final value = state.value;
    final lines = <String>[];
    final outcome = row.outcome;
    if (outcome == null) {
      if (!row.wasRead) {
        lines.add(l10n.fleetBulkWaiting);
      } else if (row.readProblem case final problem?) {
        lines.add(l10n.fleetBulkUnread(fleetProblemReason(problem, l10n)));
      } else if (row.oldValue case final old?) {
        lines.add(
          value != null && state.setting.same(old, value)
              ? '${l10n.fleetBulkAlready} ($old)'
              : '$old \u2192 ${value ?? ''}',
        );
      }
    } else {
      String why() =>
          fleetProblemReason(row.problem ?? FleetBulkProblem.other, l10n);
      lines.add(switch (outcome) {
        FleetBulkOutcome.alreadySet => l10n.fleetBulkAlready,
        FleetBulkOutcome.confirmed => l10n.fleetBulkConfirmed,
        FleetBulkOutcome.unconfirmed => l10n.fleetBulkUnconfirmed,
        FleetBulkOutcome.failed => l10n.fleetBulkFailed(why()),
        FleetBulkOutcome.unsure => l10n.fleetBulkUnsure,
        FleetBulkOutcome.undone => l10n.fleetBulkUndone,
        FleetBulkOutcome.undoFailed => l10n.fleetBulkUndoFailed(why()),
      });
      if (row.oldValue case final old?
          when value != null &&
              (outcome == FleetBulkOutcome.confirmed ||
                  outcome == FleetBulkOutcome.unconfirmed ||
                  outcome == FleetBulkOutcome.unsure)) {
        lines.add('$old \u2192 $value');
      }
      if (row.reply case final reply?) lines.add(l10n.fleetBulkReply(reply));
      if (row.late) lines.add(l10n.fleetBulkLate);
      if (row.reboot) lines.add(l10n.fleetBulkReboot);
    }
    return lines.isEmpty ? null : lines.join('\n');
  }
}

/// How one repeater's part of the change went, as an icon.
class _RowIcon extends StatelessWidget {
  const _RowIcon({required this.row, required this.busy});

  final FleetBulkRow row;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const SizedBox.square(
        dimension: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final error = Theme.of(context).colorScheme.error;
    return switch (row.outcome) {
      null =>
        row.readProblem != null
            ? Icon(Icons.help_outline, color: error)
            : const Icon(Icons.schedule),
      FleetBulkOutcome.alreadySet => const Icon(Icons.remove_done),
      FleetBulkOutcome.confirmed => const Icon(Icons.check_circle_outline),
      FleetBulkOutcome.unconfirmed ||
      FleetBulkOutcome.unsure => const Icon(Icons.help_outline),
      FleetBulkOutcome.failed ||
      FleetBulkOutcome.undoFailed => Icon(Icons.error_outline, color: error),
      FleetBulkOutcome.undone => const Icon(Icons.undo),
    };
  }
}

/// A bar for a run in progress, with a way to stop it.
class _Progress extends StatelessWidget {
  const _Progress({
    required this.text,
    required this.done,
    required this.total,
    required this.stopping,
    required this.onStop,
  });

  final String text;
  final int done;
  final int total;
  final bool stopping;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(stopping ? context.l10n.fleetStopping : text),
      const SizedBox(height: 8),
      Semantics(
        label: text,
        child: LinearProgressIndicator(value: total == 0 ? null : done / total),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const ValueKey('fleet-bulk-stop'),
        icon: const Icon(Icons.stop),
        label: Text(context.l10n.stop),
        onPressed: stopping ? null : onStop,
      ),
    ],
  );
}
