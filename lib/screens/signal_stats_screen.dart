import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/field_stats.dart' show statsFileSaverProvider;
import '../app/safety.dart' show safetyClockProvider;
import '../app/signal_stats.dart';
import '../app/time_ago.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import 'history_chart.dart';

/// How strong the packets the radio heard on this connection were.
class SignalStatsScreen extends ConsumerStatefulWidget {
  const SignalStatsScreen({super.key});

  @override
  ConsumerState<SignalStatsScreen> createState() => _SignalStatsScreenState();
}

class _SignalStatsScreenState extends ConsumerState<SignalStatsScreen> {
  /// A week is never kept, so it isn't offered.
  static const _ranges = [
    TelemetryRange.hour,
    TelemetryRange.sixHours,
    TelemetryRange.day,
    TelemetryRange.all,
  ];

  TelemetryRange _range = TelemetryRange.hour;

  Future<void> _export(List<SignalMinute> minutes, [ShareFrom? share]) =>
      exportStats(
        context,
        ref,
        'signal-statistics.csv',
        signalCsv(minutes),
        share: share,
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final stats = ref.watch(shownSignalStatsProvider);
    final now = ref.read(safetyClockProvider)();
    final shown = stats.within(_range.span, now);
    String dbm(double v) => '${v.toStringAsFixed(0)} dBm';
    String db(double v) => '${v.toStringAsFixed(1)} dB';
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.statSignalTitle),
        actions: [
          IconButton(
            key: const ValueKey('signal-export'),
            tooltip: l10n.rcardExport,
            icon: const Icon(Icons.save_alt),
            onPressed: shown.minutes.isEmpty
                ? null
                : () => _export(shown.minutes),
          ),
          ShareIconButton(
            key: const ValueKey('signal-share'),
            onShare: shown.minutes.isEmpty
                ? null
                : (from) => _export(shown.minutes, from),
          ),
          IconButton(
            key: const ValueKey('signal-clear'),
            tooltip: l10n.statCountAgain,
            icon: const Icon(Icons.restart_alt),
            onPressed: stats.packets == 0
                ? null
                : ref.read(signalStatsProvider.notifier).clear,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(Gap.lg),
        children: [
          Text(l10n.statSignalIntro, style: theme.textTheme.bodySmall),
          const SizedBox(height: Gap.md),
          SegmentedButton<TelemetryRange>(
            segments: [
              for (final r in _ranges)
                ButtonSegment(value: r, label: Text(r.label(l10n))),
            ],
            selected: {_range},
            onSelectionChanged: (s) => setState(() => _range = s.first),
          ),
          const SizedBox(height: Gap.md),
          if (stats.since case final since?)
            Text(
              l10n.statCountingSince(
                timeAgo(since.millisecondsSinceEpoch ~/ 1000, now, l10n),
              ),
              style: theme.textTheme.bodySmall,
            ),
          if (shown.rssi.count == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                l10n.statNothingHeard,
                key: const ValueKey('signal-nothing'),
                textAlign: TextAlign.center,
              ),
            )
          else ...[
            const SizedBox(height: Gap.sm),
            Text(
              l10n.statPacketsHeard(shown.rssi.count),
              key: const ValueKey('signal-count'),
              style: theme.textTheme.titleMedium,
            ),
            _SpreadCard(
              key: const ValueKey('signal-rssi'),
              title: l10n.statStrength,
              spread: shown.rssi,
              format: dbm,
              apart: db,
            ),
            _SpreadCard(
              key: const ValueKey('signal-snr'),
              title: l10n.statSnr,
              spread: shown.snr,
              format: db,
              apart: db,
            ),
            Text(l10n.statSpreadNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: Gap.sm),
            HistoryChartCard(
              label: l10n.statStrengthByMinute,
              points: [
                for (final m in shown.minutes)
                  (at: m.start, value: m.rssi.mean),
              ],
              format: dbm,
              minSpan: 10,
            ),
            HistoryChartCard(
              label: l10n.statSnrByMinute,
              points: [
                for (final m in shown.minutes) (at: m.start, value: m.snr.mean),
              ],
              format: db,
              minSpan: 5,
            ),
          ],
        ],
      ),
    );
  }
}

/// Saves [csv] under [name] and says whether it worked.
Future<void> exportStats(
  BuildContext context,
  WidgetRef ref,
  String name,
  String csv, {
  ShareFrom? share,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  String? said;
  try {
    final saved = await handOver(
      share,
      ref.read(statsFileSaverProvider),
      name,
      Uint8List.fromList(utf8.encode(csv)),
    );
    if (saved ?? false) said = l10n.statSaved;
  } on Object catch (e) {
    said = l10n.exportFailed(e);
  }
  // Nothing to say when the person closed the save window.
  if (said != null) messenger.showSnackBar(SnackBar(content: Text(said)));
}

class _SpreadCard extends StatelessWidget {
  const _SpreadCard({
    required this.title,
    required this.spread,
    required this.format,
    required this.apart,
    super.key,
  });

  final String title;
  final Spread spread;
  final String Function(double) format;

  /// The spread's own unit: a difference between two dBm is in dB.
  final String Function(double) apart;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: Gap.xs),
            StatLine(l10n.statAverage, format(spread.mean)),
            StatLine(l10n.statLowest, format(spread.low)),
            StatLine(l10n.statHighest, format(spread.high)),
            StatLine(l10n.statSpread, apart(spread.deviation)),
          ],
        ),
      ),
    );
  }
}

/// A name and its value, read out together.
class StatLine extends StatelessWidget {
  const StatLine(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          const SizedBox(width: Gap.sm),
          Text(value),
        ],
      ),
    ),
  );
}
