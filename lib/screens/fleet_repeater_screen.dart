import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/fleet.dart';
import '../app/fleet_poll.dart';
import '../app/fleet_radio.dart';
import '../app/fleet_station.dart';
import '../app/safety.dart';
import '../app/telemetry.dart' show TelemetryPoint;
import '../l10n/l10n.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/notice.dart';
import 'fleet_cards.dart';
import 'fleet_screen.dart';
import 'fleet_station_screen.dart';
import 'history_chart.dart';
import '../widgets/light_tap.dart';

/// How far back the fleet charts can reach, in days.
const fleetChartDays = [1, 7, 30, 90];

/// One of the person's repeaters: what it last reported, its key, its
/// saved password, and battery and noise over time.
class FleetRepeaterScreen extends ConsumerStatefulWidget {
  const FleetRepeaterScreen({required this.repeaterKey, super.key});

  /// The repeater's public key in hex.
  final String repeaterKey;

  @override
  ConsumerState<FleetRepeaterScreen> createState() =>
      _FleetRepeaterScreenState();
}

class _FleetRepeaterScreenState extends ConsumerState<FleetRepeaterScreen> {
  final _password = TextEditingController();
  int _days = 7;

  String get _key => widget.repeaterKey;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _poll() async {
    final l10n = context.l10n;
    final started = await ref
        .read(fleetPollProvider.notifier)
        .pollAll(only: _key);
    if (!started && mounted) {
      showNotice(
        context,
        ref.read(fleetRadioProvider) == null
            ? l10n.connectToTheRadioFirst
            : ref.read(fleetPollProvider).running
            ? l10n.fleetBusy
            : l10n.fleetRadioBusy,
      );
    }
  }

  Future<void> _copy() async {
    final l10n = context.l10n;
    await Clipboard.setData(ClipboardData(text: _key));
    if (mounted) showNotice(context, l10n.fleetKeyCopied);
  }

  Future<void> _savePassword() async {
    final l10n = context.l10n;
    if (_password.text.isEmpty) return;
    final kept = await ref
        .read(fleetSecretsProvider)
        .write(_key, _password.text);
    ref.invalidate(fleetHasPasswordProvider(_key));
    if (!mounted) return;
    if (kept) {
      _password.clear();
    } else {
      showNotice(context, l10n.fleetPasswordNotSaved);
    }
  }

  Future<void> _clearPassword() async {
    await ref.read(fleetSecretsProvider).delete(_key);
    ref.invalidate(fleetHasPasswordProvider(_key));
    _password.clear();
  }

  Future<void> _remove(FleetRepeater repeater) async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.fleetRemoveTitle(repeater.label)),
        content: Text(l10n.fleetRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('fleet-remove-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await ref.read(fleetStoreProvider).remove(_key);
    await ref.read(fleetSecretsProvider).delete(_key);
    ref.invalidate(fleetHasPasswordProvider(_key));
    if (mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final fleet = ref.watch(fleetProvider).value ?? const <FleetRepeater>[];
    final repeater = fleet.where((r) => r.key == _key).firstOrNull;
    if (repeater == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.fleetTitle)));
    }
    final now = ref.watch(safetyClockProvider)();
    final poll = ref.watch(fleetPollProvider);
    final hasPassword = ref.watch(fleetHasPasswordProvider(_key)).value;
    final cutoff = now.subtract(Duration(days: _days));
    final history = [
      for (final p
          in ref.watch(fleetHistoryProvider(_key)).value ??
              const <FleetPoint>[])
        if (!p.at.isBefore(cutoff)) p,
    ];
    final fromStation = [
      for (final r
          in ref.watch(stationRecordProvider(_key)).value?.readings ??
              const <StationReading>[])
        if (!r.at.isBefore(cutoff)) r,
    ];
    int byTime(TelemetryPoint a, TelemetryPoint b) => a.at.compareTo(b.at);
    final battery = <TelemetryPoint>[
      for (final p in history)
        if (p.batteryMv > 0) (at: p.at, value: p.batteryMv / 1000),
      for (final r in fromStation)
        if (r.batteryMv case final mv?) (at: r.at, value: mv / 1000),
    ]..sort(byTime);
    final noise = <TelemetryPoint>[
      for (final p in history) (at: p.at, value: p.noiseFloor.toDouble()),
      for (final r in fromStation)
        if (r.noiseFloor case final floor?) (at: r.at, value: floor.toDouble()),
    ]..sort(byTime);
    final lowLine = battery.isEmpty
        ? fleetLowCellVolts
        : fleetLowCellVolts * fleetCells(battery.last.value);
    return Scaffold(
      appBar: AppBar(title: Text(repeater.label)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            key: const ValueKey('fleet-repeater-list'),
            padding: EdgeInsets.fromLTRB(12, 8, 12, roomUnderList(context)),
            children: [
              FleetHealthCard(
                repeater: repeater,
                status: fleetStatus(
                  repeater.health,
                  now,
                  newest: newestFirmware(fleet),
                ),
                now: now,
                lastHeard: ref.watch(fleetLastHeardProvider)[_key],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.icon(
                    key: const ValueKey('fleet-poll-now'),
                    icon: poll.running && poll.current == _key
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync),
                    label: Text(l10n.fleetPollNow),
                    onPressed: poll.running ? null : _poll,
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.fleetKey,
                              style: theme.textTheme.titleSmall,
                            ),
                            const SizedBox(height: 4),
                            SelectableText(
                              _key.toUpperCase(),
                              style: const TextStyle(fontFamily: 'monospace'),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('fleet-copy-key'),
                        tooltip: l10n.fleetCopyKey,
                        icon: const Icon(Icons.copy),
                        onPressed: _copy,
                      ),
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.fleetPasswordTitle,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      if (hasPassword != null)
                        Text(
                          hasPassword
                              ? l10n.fleetPasswordSaved
                              : l10n.fleetPasswordNone,
                        ),
                      TextField(
                        key: const ValueKey('fleet-password'),
                        controller: _password,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: l10n.fleetPasswordNew,
                          helperText: l10n.fleetAddPasswordNote,
                          helperMaxLines: 3,
                        ),
                        onSubmitted: (_) => _savePassword(),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton.tonal(
                            key: const ValueKey('fleet-password-save'),
                            onPressed: _savePassword,
                            child: Text(l10n.save),
                          ),
                          if (hasPassword ?? false)
                            TextButton(
                              key: const ValueKey('fleet-password-clear'),
                              onPressed: _clearPassword,
                              child: Text(l10n.fleetPasswordClear),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final days in fleetChartDays)
                      ChoiceChip(
                        key: ValueKey('fleet-days-$days'),
                        label: Text(l10n.fleetDays(days)),
                        selected: _days == days,
                        onSelected: ticked((_) => setState(() => _days = days)),
                      ),
                  ],
                ),
              ),
              if (fromStation.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    l10n.grepStationMixed(
                      fromStation.length,
                      fromStation.length + history.length,
                    ),
                  ),
                ),
              if (ref.watch(stationRecordProvider(_key)).value
                  case StationRecord(:final firmware?))
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    '${l10n.grepStationFrom}: ${l10n.fleetFirmware} $firmware',
                  ),
                ),
              if (history.isEmpty && fromStation.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(l10n.fleetNoHistory, textAlign: TextAlign.center),
                ),
              if (battery.isNotEmpty) ...[
                HistoryChartCard(
                  key: const ValueKey('fleet-chart-battery'),
                  label: l10n.infoBattery,
                  points: battery,
                  reference: lowLine,
                  format: (v) => '${v.toStringAsFixed(2)} V',
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    l10n.fleetLowLine(lowLine.toStringAsFixed(1)),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
              if (noise.isNotEmpty)
                HistoryChartCard(
                  key: const ValueKey('fleet-chart-noise'),
                  label: l10n.noiseFloor,
                  points: noise,
                  format: (v) => '${v.round()} dBm',
                ),
              if (history.isNotEmpty || fromStation.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('fleet-readings'),
                    icon: const Icon(Icons.list),
                    label: Text(l10n.grepStationAll),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => FleetReadingsScreen(
                          repeaterKey: _key,
                          name: repeater.label,
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('fleet-remove'),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(l10n.fleetRemove),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: () => _remove(repeater),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
