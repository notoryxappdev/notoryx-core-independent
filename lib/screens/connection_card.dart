import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/battery_level.dart';
import '../app/connection.dart';
import '../app/packet_log.dart';
import '../app/radio_connector.dart';
import '../app/radio_stats.dart';
import '../app/saved_radio.dart';
import '../app/telemetry.dart';
import '../app/troubleshooting.dart' show Trouble;
import '../l10n/l10n.dart';
import 'connection_error_help.dart';
import 'troubleshooting_screen.dart';

/// How a radio is reached, in words.
String radioLinkName(AppLocalizations l10n, RadioTarget target) =>
    switch (target) {
      BleTarget() => l10n.bluetoothHeader,
      UsbTarget() => l10n.usbHeader,
      TcpTarget() => l10n.wifiHeader,
      DemoTarget() => l10n.demoTitle,
    };

/// The connected or saved radio: how it is doing, its details, and buttons
/// to get it back, let go of it or forget it. Shows nothing when there is no
/// radio to speak of.
class RadioConnectionCard extends ConsumerWidget {
  const RadioConnectionCard({required this.onConnect, super.key});

  /// Connects to a radio the way the page does, ending its search first.
  final void Function(RadioTarget target) onConnect;

  Future<void> _forget(BuildContext context, WidgetRef ref, String name) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.connForgetTitle(name)),
        content: Text(l10n.connForgetBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('connection-forget-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.connForget),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    await forgetRadio(ref);
    messenger.showSnackBar(SnackBar(content: Text(l10n.connForgotten(name))));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state = ref.watch(connectionProvider);
    final saved = ref.watch(savedRadioProvider).value;
    final controller = ref.read(connectionProvider.notifier);
    final target = switch (state) {
      Connected(:final target) ||
      Reconnecting(:final target) ||
      Connecting(:final target) => target,
      _ => saved?.target,
    };
    if (target == null) return const SizedBox.shrink();
    final name = switch (state) {
      Connected(:final radio) => radio.self.name,
      Reconnecting(:final radioName) => radioName,
      Connecting() => target.label,
      _ => saved!.radioName,
    };
    final (icon, status, colour) = switch (state) {
      Connected() => (
        Icons.check_circle_outline,
        l10n.connStatusConnected,
        theme.colorScheme.primary,
      ),
      Reconnecting() => (
        Icons.sync,
        l10n.reconnectingToRadio,
        theme.colorScheme.tertiary,
      ),
      Connecting() => (
        Icons.sync,
        l10n.connectingTo(target.label),
        theme.colorScheme.tertiary,
      ),
      _ => (
        Icons.link_off,
        l10n.connStatusNotConnected,
        theme.colorScheme.onSurfaceVariant,
      ),
    };
    final error = switch (state) {
      Disconnected(:final error) ||
      ViewingSaved(:final error) ||
      Reconnecting(:final error) => error,
      _ => null,
    };
    return Card(
      key: const ValueKey('connection-card'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(name, style: theme.textTheme.titleMedium),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(icon, size: 18, color: colour),
                const SizedBox(width: 8),
                Expanded(child: Text(status)),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  connectionErrorText(l10n, error),
                  key: const ValueKey('connection-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ConnectionErrorHelp(
              error: error,
              onBluetoothOn: state is Reconnecting
                  ? controller.retryNow
                  : () => onConnect(target),
            ),
            if (error != null && state is! Connected)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('connection-trouble'),
                  onPressed: () => openTrouble(context, Trouble.cannotConnect),
                  child: Text(l10n.trblTitle),
                ),
              ),
            const SizedBox(height: 8),
            _Detail(
              l10n.connLinkType,
              target.label == name
                  ? radioLinkName(l10n, target)
                  : '${radioLinkName(l10n, target)} · ${target.label}',
            ),
            if (state is Connected) _LiveDetails(state: state),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (state is Connected) ...[
                  FilledButton.tonal(
                    key: const ValueKey('connection-disconnect'),
                    onPressed: () => unawaited(controller.disconnect()),
                    child: Text(l10n.disconnect),
                  ),
                  OutlinedButton(
                    key: const ValueKey('connection-reconnect'),
                    onPressed: () => unawaited(controller.reconnect()),
                    child: Text(l10n.connReconnect),
                  ),
                ] else if (state is Reconnecting) ...[
                  FilledButton.tonal(
                    key: const ValueKey('connection-try-now'),
                    onPressed: controller.retryNow,
                    child: Text(l10n.tryNow),
                  ),
                  OutlinedButton(
                    key: const ValueKey('connection-stop'),
                    onPressed: () => unawaited(controller.disconnect()),
                    child: Text(l10n.connStopTrying),
                  ),
                ] else if (state is Connecting)
                  OutlinedButton(
                    key: const ValueKey('connection-cancel'),
                    onPressed: () => unawaited(controller.disconnect()),
                    child: Text(l10n.cancel),
                  )
                else
                  FilledButton(
                    key: const ValueKey('connection-reconnect'),
                    onPressed: () => onConnect(target),
                    child: Text(l10n.connReconnect),
                  ),
                if (saved != null && state is! Connecting)
                  TextButton(
                    key: const ValueKey('connection-forget'),
                    onPressed: () =>
                        unawaited(_forget(context, ref, saved.radioName)),
                    child: Text(l10n.connForget),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the connected radio says about itself right now.
class _LiveDetails extends ConsumerWidget {
  const _LiveDetails({required this.state});

  final Connected state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radio = state.radio;
    final (:self, :device, :key) = radio;
    final volts = batteryVolts(
      ref.watch(latestTelemetryProvider(key)).value?[key],
    );
    final type = ref.watch(ownBatteryTypeProvider(key)).value;
    final percent = volts == null ? null : batteryPercent(volts, type);
    final packet = ref.watch(packetLogProvider).lastOrNull;
    final stats = ref.watch(radioStatsHistoryProvider(key)).value?.lastOrNull;
    final snr = packet?.snr ?? stats?.lastSnr;
    final rssi = packet?.rssi ?? stats?.lastRssi;
    final id = [for (var i = 0; i < 12; i += 2) key.substring(i, i + 2)]
        .join(' ')
        .toUpperCase();
    return Column(
      children: [
        if (volts != null)
          _Detail(
            l10n.infoBattery,
            [
              if (percent != null) l10n.battPercent(percent),
              '${volts.toStringAsFixed(2)} V',
            ].join(' · '),
          ),
        if (snr != null && rssi != null)
          _Detail(
            l10n.statsLastSignal,
            '$rssi dBm · SNR ${snr.toStringAsFixed(1)} dB',
          ),
        _Detail(l10n.infoModel, device.manufacturer ?? l10n.unknownValue),
        _Detail(
          l10n.infoFirmware,
          l10n.firmwareVersionText(
            device.firmwareVersion ?? l10n.unknownValue,
            device.firmwareVersionCode,
          ),
        ),
        _Detail(l10n.connKeyStart, id),
        _Detail(
          l10n.loraSettings,
          '${self.frequencyMhz.toStringAsFixed(3)} MHz · '
          '${_short(self.bandwidthKhz)} kHz · '
          'SF${self.spreadingFactor} · CR${self.codingRate}',
        ),
      ],
    );
  }

  static String _short(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(width: 8),
        Expanded(flex: 3, child: Text(value)),
      ],
    ),
  );
}
