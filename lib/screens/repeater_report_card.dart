import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/repeater_report.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/server_history.dart';
import '../l10n/l10n.dart';

/// A repeater's report card: what the status checks and neighbour lists
/// kept on this phone add up to, with a CSV export and a switch to repeat
/// the status check while the page is open.
class RepeaterReportCard extends ConsumerStatefulWidget {
  const RepeaterReportCard({
    required this.radioKey,
    required this.nodeKey,
    required this.name,
    required this.version,
    required this.onCheck,
    super.key,
  });

  final String radioKey;
  final String nodeKey;

  /// The repeater's name, for the export's file name.
  final String name;

  /// Changes after each new status reply, so the card reloads.
  final int version;

  /// Asks the repeater for its status once more.
  final VoidCallback onCheck;

  @override
  ConsumerState<RepeaterReportCard> createState() => _RepeaterReportCardState();
}

typedef _Kept = ({List<ServerCheck> checks, Map<String, NeighbourSeen> seen});

class _RepeaterReportCardState extends ConsumerState<RepeaterReportCard>
    with AutomaticKeepAliveClientMixin {
  /// The repeating check goes on while the card is scrolled out of view.
  @override
  bool get wantKeepAlive => _repeat != null;

  late Future<_Kept> _kept = _load();
  Timer? _repeat;

  Future<_Kept> _load() async {
    final store = ref.read(storeProvider);
    return (
      checks: await loadServerChecks(store, widget.radioKey, widget.nodeKey),
      seen: await loadNeighboursSeen(store, widget.radioKey, widget.nodeKey),
    );
  }

  @override
  void didUpdateWidget(RepeaterReportCard old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) _kept = _load();
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  void _setRepeat(bool on) {
    _repeat?.cancel();
    setState(() {
      _repeat = on
          ? Timer.periodic(
              ref.read(reportRepeatEveryProvider),
              (_) => widget.onCheck(),
            )
          : null;
    });
    updateKeepAlive();
  }

  Future<void> _export(List<ServerCheck> checks, [ShareFrom? share]) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    bool? saved = false;
    try {
      saved = await handOver(
        share,
        ref.read(reportFileSaverProvider),
        reportFileName(widget.name),
        Uint8List.fromList(utf8.encode(reportCsv(checks))),
      );
    } on Object {
      saved = false;
    }
    if (saved == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(saved ? l10n.rcardExported : l10n.rcardNotExported),
      ),
    );
  }

  static String _volts(num millivolts) =>
      '${(millivolts / 1000).toStringAsFixed(2)} V';

  static String _change(double millivolts) =>
      '${millivolts >= 0 ? '+' : '-'}'
      '${(millivolts.abs() / 1000).toStringAsFixed(2)} V';

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    return FutureBuilder<_Kept>(
      future: _kept,
      builder: (context, snap) {
        final kept = snap.data;
        final checks = kept?.checks ?? const <ServerCheck>[];
        final r = repeaterReport(
          checks,
          kept?.seen ?? const {},
          ref.read(safetyClockProvider)(),
        );
        return Card(
          key: const ValueKey('rcard'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.rcardTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                if (r.checks == 0)
                  Text(l10n.rcardEmpty)
                else ...[
                  _Line(l10n.rcardChecks, '${r.checks}'),
                  _Line(l10n.rcardDays, '${r.days}'),
                  _Line(l10n.rcardRestarts, '${r.restarts}'),
                  _Line(l10n.rcardLongestUp, spanText(r.longestUpSeconds)),
                  if (r.batteryNow case final mv?)
                    _Line(l10n.rcardBatteryNow, _volts(mv)),
                  if (r.batteryLowest case final mv?)
                    _Line(l10n.rcardBatteryLowest, _volts(mv)),
                  if (r.batteryPerWeek case final mv?)
                    _Line(l10n.rcardBatteryPerWeek, _change(mv)),
                  if (r.noiseAverage case final dbm?)
                    _Line(l10n.rcardNoiseAverage, '${dbm.round()} dBm'),
                  if (r.noiseWorst case final dbm?)
                    _Line(l10n.rcardNoiseWorst, '$dbm dBm'),
                  _Line(l10n.rcardNewErrors, '${r.newErrors}'),
                ],
                if (r.neighbours > 0) ...[
                  _Line(l10n.rcardNeighbours, '${r.neighbours}'),
                  _Line(l10n.rcardNeighboursNew, '${r.newNeighbours}'),
                  _Line(l10n.rcardNeighboursQuiet, '${r.quietNeighbours}'),
                ],
                if (r.checks > 0)
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.file_download_outlined),
                        label: Text(l10n.rcardExport),
                        onPressed: () => _export(checks),
                      ),
                      ShareButton(
                        key: const ValueKey('rcard-share'),
                        onShare: (from) => _export(checks, from),
                      ),
                    ],
                  ),
                SwitchListTile(
                  key: const ValueKey('rcard-repeat'),
                  contentPadding: EdgeInsets.zero,
                  value: _repeat != null,
                  onChanged: _setRepeat,
                  title: Text(l10n.rcardRepeat),
                  subtitle: Text(l10n.rcardRepeatHint),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(width: 12),
        Text(value),
      ],
    ),
  );
}
