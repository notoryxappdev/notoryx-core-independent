import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/fleet.dart';
import '../app/fleet_station.dart';
import '../l10n/l10n.dart';
import '../widgets/core_nav_bar.dart';

/// Fetches what the person's own station knows about their repeaters. It
/// asks only when the button is tapped.
class FleetStationScreen extends ConsumerStatefulWidget {
  const FleetStationScreen({super.key});

  @override
  ConsumerState<FleetStationScreen> createState() => _FleetStationScreenState();
}

class _FleetStationScreenState extends ConsumerState<FleetStationScreen> {
  final _address = TextEditingController();
  bool _bad = false;
  FleetAddProblem? _addProblem;

  @override
  void initState() {
    super.initState();
    ref.read(stationStoreProvider).address().then((saved) {
      if (mounted && _address.text.isEmpty) _address.text = saved;
    });
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    final l10n = context.l10n;
    final text = _address.text.trim();
    final station = parseStation(text);
    setState(() {
      _bad = station == null;
      _addProblem = null;
    });
    if (station == null) {
      // Emptying the field forgets the address.
      if (text.isEmpty) await ref.read(stationStoreProvider).saveAddress('');
      return;
    }
    if (stationInTheOpen(station)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.grepStationOpenTitle),
          content: Text(l10n.grepStationOpen(station.host)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              key: const ValueKey('station-open-ok'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.grepStationAnyway),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    await ref.read(stationStoreProvider).saveAddress(text);
    if (mounted) await ref.read(stationFetchProvider.notifier).fetch(station);
  }

  Future<void> _add(StationRepeater repeater) async {
    FleetAddProblem? problem;
    try {
      await ref.read(stationFetchProvider.notifier).addToFleet(repeater);
    } on FleetAddProblem catch (e) {
      problem = e;
    }
    if (mounted) setState(() => _addProblem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state = ref.watch(stationFetchProvider);
    final names = {
      for (final r in ref.watch(fleetProvider).value ?? const <FleetRepeater>[])
        r.key: r.label,
    };
    final results = [
      for (final MapEntry(:key, :value) in state.added.entries)
        (names[key] ?? '', l10n.grepStationNew(value)),
      for (final key in state.failed) (names[key] ?? '', l10n.grepStationOdd),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.grepStationTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, 8, 16, roomUnderList(context)),
            children: [
              Text(l10n.grepStationIntro(stationDays)),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('station-address'),
                controller: _address,
                enabled: !state.running,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.grepStationAddress,
                  helperText: l10n.grepStationAddressHelp(stationPort),
                  helperMaxLines: 3,
                  errorText: _bad ? l10n.grepStationBadAddress : null,
                  errorMaxLines: 3,
                ),
                onSubmitted: (_) => _fetch(),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: state.running
                    ? OutlinedButton.icon(
                        key: const ValueKey('station-stop'),
                        icon: const Icon(Icons.stop),
                        label: Text(l10n.stop),
                        onPressed: ref.read(stationFetchProvider.notifier).stop,
                      )
                    : FilledButton.icon(
                        key: const ValueKey('station-fetch'),
                        icon: const Icon(Icons.download),
                        label: Text(l10n.grepStationFetch),
                        onPressed: _fetch,
                      ),
              ),
              if (state.running)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(
                    value: state.total == 0 ? null : state.done / state.total,
                  ),
                ),
              if (state.problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(switch (problem) {
                    StationProblem.noAnswer => l10n.grepStationNoAnswer,
                    StationProblem.signIn => l10n.grepStationSignIn,
                    StationProblem.notStation => l10n.grepStationNot,
                    StationProblem.tooBig => l10n.grepStationTooBig,
                    StationProblem.stopped => l10n.grepStationStopped,
                  }),
                ),
              if (state.finished && state.problem == null && results.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(l10n.grepStationNone),
                ),
              for (final (name, result) in results)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(name),
                  subtitle: Text(result),
                ),
              if (state.others.isNotEmpty) ...[
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text(
                    l10n.grepStationOthers,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (_addProblem case final problem?)
                  Text(
                    problem == FleetAddProblem.full
                        ? l10n.fleetAddFull(fleetMax)
                        : l10n.fleetAddListed,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                for (final r in state.others)
                  ListTile(
                    key: ValueKey('station-other-${r.key}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      r.name.isEmpty
                          ? r.key.substring(0, 12).toUpperCase()
                          : r.name,
                    ),
                    subtitle: Text(r.key.substring(0, 12).toUpperCase()),
                    trailing: TextButton(
                      onPressed: () => _add(r),
                      child: Text(l10n.add),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Every reading kept of one repeater, the newest first, each with where it
/// came from: this phone's radio or the station.
class FleetReadingsScreen extends ConsumerWidget {
  const FleetReadingsScreen({
    required this.repeaterKey,
    required this.name,
    super.key,
  });

  final String repeaterKey;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final own =
        ref.watch(fleetHistoryProvider(repeaterKey)).value ??
        const <FleetPoint>[];
    final record =
        ref.watch(stationRecordProvider(repeaterKey)).value ??
        const StationRecord();
    final rows = <({DateTime at, List<String> values, bool station})>[
      for (final p in own)
        (
          at: p.at,
          station: false,
          values: [
            if (p.batteryMv > 0) _volts(p.batteryMv),
            '${p.noiseFloor} dBm',
          ],
        ),
      for (final r in record.readings)
        (
          at: r.at,
          station: true,
          values: [
            if (r.batteryMv case final mv?) _volts(mv),
            if (r.noiseFloor case final noise?) '$noise dBm',
            if (r.rssi case final rssi?) 'RSSI $rssi dBm',
            if (r.snr case final snr?) 'SNR ${snr.toStringAsFixed(1)} dB',
            if (r.upSeconds case final up?)
              '${l10n.statUpFor} ${l10n.fleetDays(up ~/ 86400)}',
            if (r.neighbours case final count?) '${l10n.neighbors}: $count',
          ],
        ),
    ]..sort((a, b) => b.at.compareTo(a.at));
    final date = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.grepStationReadings(name))),
      body: ListView.builder(
        padding: EdgeInsets.only(bottom: roomUnderList(context)),
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final r = rows[i];
          final at = r.at.toLocal();
          return ListTile(
            leading: Icon(r.station ? Icons.dns_outlined : Icons.cell_tower),
            title: Text(
              '${date.formatMediumDate(at)} '
              '${TimeOfDay.fromDateTime(at).format(context)}',
            ),
            subtitle: Text(
              '${r.values.join(' · ')}\n'
              '${r.station ? l10n.grepStationFrom : l10n.grepStationFromRadio}',
            ),
            isThreeLine: true,
          );
        },
      ),
    );
  }

  static String _volts(int mv) => '${(mv / 1000).toStringAsFixed(2)} V';
}
