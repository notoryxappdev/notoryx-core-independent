import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/battery_watch.dart';
import '../app/connection.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/telemetry.dart' show readingAge;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import 'history_chart.dart';

/// Battery watch: the automatic checks, and one card per repeater with how
/// full its battery is and where it is heading.
class BatteryWatchScreen extends ConsumerWidget {
  const BatteryWatchScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final rows = radioKey == null
        ? null
        : ref.watch(batteryRowsProvider(radioKey));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.battTitle)),
      body: radioKey == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.battNoRadio, textAlign: TextAlign.center),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: (rows?.length ?? 0) + 2,
              itemBuilder: (context, i) {
                if (i == 0) return BatteryAutoPanel(radioKey: radioKey);
                if (i == 1) {
                  return rows != null && rows.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            l10n.battEmptyList,
                            textAlign: TextAlign.center,
                          ),
                        )
                      : const SizedBox.shrink();
                }
                final row = rows![i - 2];
                return BatteryWatchCard(
                  key: ValueKey('battery-${row.nodeKey}'),
                  radioKey: radioKey,
                  nodeKey: row.nodeKey,
                  name: row.name,
                );
              },
            ),
    );
  }
}

/// The automatic checks: how often, what they cost, whether to notify, and
/// adding a repeater.
class BatteryAutoPanel extends ConsumerWidget {
  const BatteryAutoPanel({required this.radioKey, super.key});

  final String radioKey;

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final contacts = ref.read(contactsProvider(radioKey)).value ?? const [];
    final entries =
        ref.read(batteryEntriesProvider(radioKey)).value ??
        const <String, BatteryEntry>{};
    final free = [
      for (final c in contacts)
        if (batteryWatchable(c.type) &&
            !(entries[c.publicKey]?.watched ?? false))
          c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final picked = await showDialog<Contact>(
      context: context,
      builder: (_) => _AddRepeaterDialog(contacts: free),
    );
    if (picked == null) return;
    final ok = await ref
        .read(batteryWatchStoreProvider)
        .change(radioKey, picked.publicKey, (e) => e.copyWith(watched: true));
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.battLimitReached(batteryMaxRepeaters)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final settings =
        ref.watch(batteryWatchSettingsProvider).value ??
        const BatteryWatchSettings();
    final entries =
        ref.watch(batteryEntriesProvider(radioKey)).value ??
        const <String, BatteryEntry>{};
    final anyWatched = entries.values.any((e) => e.watched);
    final store = ref.read(batteryWatchStoreProvider);
    return Card(
      key: const Key('battery-auto-panel'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.battAutoTitle,
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (!anyWatched)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(l10n.battAutoOff),
              ),
            const SizedBox(height: 8),
            Text(l10n.battAutoNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: 6),
            Text(l10n.battLoginNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            Text(l10n.battInterval),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              key: const Key('battery-interval'),
              showSelectedIcon: false,
              segments: [
                for (final h in batteryIntervalChoices)
                  ButtonSegment(value: h, label: Text(l10n.battHours(h))),
              ],
              selected: {settings.hours},
              onSelectionChanged: (s) => store.saveSettings(
                BatteryWatchSettings(hours: s.first, alerts: settings.alerts),
              ),
            ),
            SwitchListTile(
              key: const Key('battery-alerts'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.battAlertsSwitch),
              subtitle: Text(l10n.battAlertsDetail),
              value: settings.alerts,
              onChanged: (on) => store.saveSettings(
                BatteryWatchSettings(hours: settings.hours, alerts: on),
              ),
            ),
            OutlinedButton.icon(
              key: const Key('battery-add'),
              icon: const Icon(Icons.add),
              label: Text(l10n.battAddRepeater),
              onPressed: () => _add(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddRepeaterDialog extends StatelessWidget {
  const _AddRepeaterDialog({required this.contacts});

  final List<Contact> contacts;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.battAddRepeater),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      content: SizedBox(
        width: double.maxFinite,
        child: contacts.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(l10n.battNoRepeaters),
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: contacts.length,
                itemBuilder: (context, i) => ListTile(
                  leading: const Icon(Icons.cell_tower),
                  title: Text(contacts[i].name),
                  onTap: () => Navigator.pop(context, contacts[i]),
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
      ],
    );
  }
}

/// The words for [status].
String batteryStatusLabel(AppLocalizations l10n, BatteryStatus status) =>
    switch (status) {
      BatteryStatus.low => l10n.battStatusLow,
      BatteryStatus.fallingFast => l10n.battStatusFalling,
      BatteryStatus.noRecent => l10n.battStatusNoRecent,
      BatteryStatus.fine => l10n.battStatusFine,
      BatteryStatus.unknown => l10n.battStatusUnknown,
    };

/// The picture that goes with [status], so colour is never the only sign.
IconData batteryStatusIcon(BatteryStatus status) => switch (status) {
  BatteryStatus.low => Icons.battery_alert,
  BatteryStatus.fallingFast => Icons.trending_down,
  BatteryStatus.noRecent => Icons.history_toggle_off,
  BatteryStatus.fine => Icons.check_circle_outline,
  BatteryStatus.unknown => Icons.help_outline,
};

/// What a chemistry is called. These are trade names, the same in every
/// language.
String batteryChemistryName(BatteryChemistry c) => switch (c) {
  BatteryChemistry.nmc => 'Li-ion NMC',
  BatteryChemistry.lipo => 'LiPo',
  BatteryChemistry.lipoHv => 'LiPo HV',
  BatteryChemistry.lifepo4 => 'LiFePO4',
};

/// A stretch of time in days, or in hours when shorter than two days.
String batterySpan(AppLocalizations l10n, Duration span) =>
    span >= const Duration(days: 2)
    ? l10n.battSpanDays((span.inHours / 24).round())
    : l10n.battSpanHours(span.inHours);

/// Status as an icon and words in a bordered pill.
class BatteryStatusChip extends StatelessWidget {
  const BatteryStatusChip({required this.status, super.key});

  final BatteryStatus status;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final colour = switch (status) {
      BatteryStatus.low => p.alert,
      BatteryStatus.fallingFast => p.warn,
      BatteryStatus.fine => p.signal,
      BatteryStatus.noRecent || BatteryStatus.unknown => p.muted,
    };
    return Container(
      key: Key('battery-status-${status.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(color: colour, width: 1.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(batteryStatusIcon(status), size: 18, color: colour),
          const SizedBox(width: 6),
          Flexible(child: Text(batteryStatusLabel(context.l10n, status))),
        ],
      ),
    );
  }
}

/// One repeater's battery: percent, volts, status, chart, trend, and its
/// own choices. Shown on the battery watch page and on the repeater's
/// status page.
class BatteryWatchCard extends ConsumerWidget {
  const BatteryWatchCard({
    required this.radioKey,
    required this.nodeKey,
    required this.name,
    this.title,
    super.key,
  });

  final String radioKey;
  final String nodeKey;
  final String name;

  /// What stands at the top instead of the repeater's name.
  final String? title;

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    BatteryEntry Function(BatteryEntry) change,
  ) async {
    final ok = await ref
        .read(batteryWatchStoreProvider)
        .change(radioKey, nodeKey, change);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.battLimitReached(batteryMaxRepeaters)),
        ),
      );
    }
  }

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.battClearTitle),
        content: Text(context.l10n.battClearBody(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            key: const Key('battery-clear-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.clear),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final now = ref.read(safetyClockProvider)();
    await _change(
      context,
      ref,
      (e) => BatteryEntry(
        chemistry: e.chemistry,
        cells: e.cells,
        watched: e.watched,
        lastCheck: e.lastCheck,
        clearedAt: now,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final id = (radioKey: radioKey, nodeKey: nodeKey);
    final summary =
        ref.watch(batterySummaryProvider(id)) ??
        const BatterySummary(readings: [], status: BatteryStatus.unknown);
    final entry =
        ref.watch(batteryEntriesProvider(radioKey)).value?[nodeKey] ??
        const BatteryEntry();
    final latest = summary.latest;
    final trend = summary.trend;
    final now = ref.watch(safetyClockProvider)();
    final suggested = latest == null || entry.cells != null
        ? null
        : suggestBatteryCells(latest.volts, entry.chemistry);
    final small = theme.textTheme.bodySmall;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(title ?? name, style: theme.textTheme.titleMedium),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (summary.percent case final percent?)
                  Text(
                    l10n.battPercent(percent.round()),
                    style: theme.textTheme.headlineSmall,
                  ),
                if (latest != null)
                  Text('${latest.volts.toStringAsFixed(2)} V'),
                BatteryStatusChip(status: summary.status),
              ],
            ),
            const SizedBox(height: 8),
            if (latest == null)
              Text(l10n.battNoReadings, style: small)
            else ...[
              HistoryChartCard(
                label: l10n.battChartLabel,
                points: [
                  for (final r in summary.readings) (at: r.at, value: r.volts),
                ],
                format: (v) => '${v.toStringAsFixed(2)} V',
                minSpan: 0.2,
              ),
              const SizedBox(height: 8),
              if (trend == null)
                Text(l10n.battTrendNone, style: small)
              else ...[
                Text(
                  trend.falling
                      ? l10n.battTrendFalling(
                          (-trend.voltsPerDay).toStringAsFixed(3),
                        )
                      : trend.voltsPerDay > 0.0005
                      ? l10n.battTrendRising(
                          trend.voltsPerDay.toStringAsFixed(3),
                        )
                      : l10n.battTrendFlat,
                ),
                Text(
                  l10n.battTrendBasis(
                    trend.count,
                    batterySpan(l10n, trend.span),
                  ),
                  style: small,
                ),
                Text(
                  trend.trusted
                      ? l10n.battTrendTrusted((trend.fit * 100).round())
                      : l10n.battTrendUntrusted((trend.fit * 100).round()),
                  style: small,
                ),
              ],
              if (summary.showDaysToEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    trend != null && trend.trusted
                        ? l10n.battEmptyIn(summary.daysToEmpty!.round())
                        : l10n.battEmptyMaybe(summary.daysToEmpty!.round()),
                    key: const Key('battery-days-to-empty'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              if (summary.longestGap case final gap?)
                Text(l10n.battGap(batterySpan(l10n, gap)), style: small),
              Text(
                l10n.battLastReading(readingAge(latest.at, now, l10n)),
                style: small,
              ),
            ],
            if (entry.watched && entry.misses > 0)
              Text(l10n.battUnanswered(entry.misses), style: small),
            if (suggested != null && latest != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.battCellsSuggest(
                          latest.volts.toStringAsFixed(2),
                          suggested,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const Key('battery-use-cells'),
                      onPressed: () => _change(
                        context,
                        ref,
                        (e) => e.copyWith(cells: suggested),
                      ),
                      child: Text(l10n.battCellsUse(suggested)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 170,
                  key: const Key('battery-chemistry'),
                  child: DropdownButtonFormField<BatteryChemistry>(
                    key: ValueKey(entry.chemistry),
                    initialValue: entry.chemistry,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.battChemistry),
                    items: [
                      for (final c in BatteryChemistry.values)
                        DropdownMenuItem(
                          value: c,
                          child: Text(batteryChemistryName(c)),
                        ),
                    ],
                    onChanged: (c) => c == null
                        ? null
                        : _change(
                            context,
                            ref,
                            (e) => e.copyWith(chemistry: c),
                          ),
                  ),
                ),
                SizedBox(
                  width: 150,
                  key: const Key('battery-cells'),
                  child: DropdownButtonFormField<int>(
                    key: ValueKey(entry.cellCount),
                    initialValue: entry.cellCount,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.battCells),
                    items: [
                      for (var n = 1; n <= 4; n++)
                        DropdownMenuItem(value: n, child: Text('$n')),
                    ],
                    onChanged: (n) => n == null
                        ? null
                        : _change(context, ref, (e) => e.copyWith(cells: n)),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              key: const Key('battery-auto-check'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.battAutoCheck),
              value: entry.watched,
              onChanged: (on) => _change(
                context,
                ref,
                (e) => BatteryEntry(
                  chemistry: e.chemistry,
                  cells: e.cells,
                  watched: on,
                  clearedAt: e.clearedAt,
                ),
              ),
            ),
            if (latest != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  key: const Key('battery-clear'),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(l10n.clearHistory),
                  onPressed: () => _clear(context, ref),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
