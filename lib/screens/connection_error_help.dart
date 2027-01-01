import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/bluetooth_switch.dart';
import '../app/connection.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../widgets/notice.dart';
import 'troubleshooting_screen.dart' show phoneSettingsProvider;

/// Buttons under the reason [error] from the connection state: to turn
/// Bluetooth on when it is off, and to read what the system said. Takes no
/// room when neither helps.
class ConnectionErrorHelp extends StatelessWidget {
  const ConnectionErrorHelp({
    required this.error,
    required this.onBluetoothOn,
    super.key,
  });

  final String? error;

  /// Runs once Bluetooth is on.
  final VoidCallback onBluetoothOn;

  @override
  Widget build(BuildContext context) {
    final details = switch (error) {
      final error? => connectionErrorDetails(error),
      null => null,
    };
    return Wrap(
      spacing: 8,
      children: [
        if (isBluetoothOff(error)) BluetoothOnButton(onDone: onBluetoothOn),
        if (details != null) ErrorDetailsButton(details: details),
      ],
    );
  }
}

/// Asks the phone to turn Bluetooth on, and runs [onDone] once it is. Shows
/// nothing where an app can't ask that.
class BluetoothOnButton extends ConsumerStatefulWidget {
  const BluetoothOnButton({required this.onDone, super.key});

  final VoidCallback onDone;

  @override
  ConsumerState<BluetoothOnButton> createState() => _BluetoothOnButtonState();
}

class _BluetoothOnButtonState extends ConsumerState<BluetoothOnButton> {
  bool _asking = false;

  Future<void> _ask(Future<bool> Function() turnOn) async {
    setState(() => _asking = true);
    var on = false;
    try {
      on = await turnOn();
    } on Object catch (e) {
      if (mounted) ref.read(connectionLogProvider).add('Bluetooth on: $e');
    }
    if (!mounted) return;
    setState(() => _asking = false);
    on ? widget.onDone() : showNotice(context, context.l10n.pdevBtStaysOff);
  }

  @override
  Widget build(BuildContext context) {
    final turnOn = ref.watch(bluetoothSwitchProvider);
    if (turnOn == null) return const SizedBox.shrink();
    return FilledButton.tonal(
      key: const ValueKey('bluetooth-turn-on'),
      onPressed: _asking ? null : () => unawaited(_ask(turnOn)),
      child: Text(context.l10n.pdevBtTurnOn),
    );
  }
}

/// Opens what the system said about a problem, in its own words.
class ErrorDetailsButton extends StatelessWidget {
  const ErrorDetailsButton({required this.details, super.key});

  final String details;

  @override
  Widget build(BuildContext context) => TextButton(
    key: const ValueKey('error-details'),
    onPressed: () => showErrorDetails(context, details),
    child: Text(context.l10n.pdevDetails),
  );
}

Future<void> showErrorDetails(BuildContext context, String details) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.pdevDetails),
        content: SelectableText(details),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );

/// Why the search for Bluetooth radios failed with [error], in words.
String scanProblemText(AppLocalizations l10n, Object error) => switch (error) {
  BluetoothUnavailable(:final message) => connectionErrorText(l10n, message),
  _ => l10n.pdevBtNotReady,
};

/// What helps when the search for Bluetooth radios failed with [error].
/// Takes no room when nothing here does.
class ScanProblemActions extends ConsumerWidget {
  const ScanProblemActions({
    required this.error,
    required this.onRetry,
    super.key,
  });

  final Object error;

  /// Searches again.
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = switch (error) {
      BluetoothUnavailable(:final message) => message,
      _ => null,
    };
    final phone = switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    return Wrap(
      spacing: 8,
      children: [
        if (isBluetoothOff(state)) BluetoothOnButton(onDone: onRetry),
        if (state == BluetoothUnavailable.notAllowed && phone)
          TextButton(
            key: const ValueKey('bluetooth-settings'),
            onPressed: () => unawaited(ref.read(phoneSettingsProvider)()),
            child: Text(context.l10n.trblPhoneSettings),
          ),
        if (state == null) ErrorDetailsButton(details: '$error'),
      ],
    );
  }
}

/// Says why the search for Bluetooth radios failed with [error], with what
/// helps against it, as a row in a list.
class ScanProblem extends StatelessWidget {
  const ScanProblem({required this.error, required this.onRetry, super.key});

  final Object error;

  /// Searches again.
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.bluetooth_disabled),
    title: Text(context.l10n.cantScanForRadios),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(scanProblemText(context.l10n, error)),
        ScanProblemActions(error: error, onRetry: onRetry),
      ],
    ),
  );
}
