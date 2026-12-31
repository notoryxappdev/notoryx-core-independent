import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/radio_connector.dart';
import '../app/repeater_command_line.dart';
import '../app/repeater_ota.dart';
import '../app/risky_commands.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'ota_update_screen.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// Guides an admin through updating a repeater's firmware over the air:
/// pick it and log in, read what will happen, send the command that puts
/// it in update mode, then find it over Bluetooth and hand over to the
/// app's own firmware update page.
class RepeaterOtaScreen extends ConsumerStatefulWidget {
  const RepeaterOtaScreen({super.key});

  @override
  ConsumerState<RepeaterOtaScreen> createState() => _RepeaterOtaScreenState();
}

class _RepeaterOtaScreenState extends ConsumerState<RepeaterOtaScreen> {
  final _password = TextEditingController();
  String? _picked;
  bool _loggingIn = false;
  String? _loginNote;
  bool _sending = false;
  OtaStart? _start;
  StreamSubscription<BleTarget>? _scan;
  bool _scanning = false;
  bool _scanned = false;
  String? _scanError;
  bool _showAll = false;
  final _found = <String, BleTarget>{};

  @override
  void dispose() {
    _scan?.cancel();
    _password.dispose();
    super.dispose();
  }

  Future<void> _login(Contact repeater) async {
    final l10n = context.l10n;
    final state = ref.read(connectionProvider);
    if (state is! Connected) {
      setState(() => _loginNote = l10n.connectToTheRadioFirst);
      return;
    }
    setState(() {
      _loggingIn = true;
      _loginNote = null;
    });
    String? note;
    try {
      final result = await state.sync.login(
        PublicKey.fromHex(repeater.publicKey),
        _password.text,
      );
      switch (result) {
        case LoggedIn(:final role):
          ref.read(serverRolesProvider.notifier).set(repeater.publicKey, role);
          _password.clear();
          if (role != ServerRole.admin) note = l10n.rotaNotAdmin;
        case LoginRefused():
          note = l10n.loginRefused;
        case LoginNoReply():
          note = l10n.noReplyCheckThePasswordServers;
      }
    } on RadioRequestException {
      note = l10n.theRadioCouldNotSendThe;
    }
    if (!mounted) return;
    setState(() {
      _loggingIn = false;
      _loginNote = note;
    });
  }

  Future<void> _sendStart(Contact repeater) async {
    final l10n = context.l10n;
    final line = ref.read(repeaterCommandLineProvider(repeater.publicKey));
    if (line == null) {
      setState(() => _start = (outcome: OtaStartOutcome.notSent, reply: ''));
      return;
    }
    if (isDestructiveCommand(startOtaCommand)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.rotaConfirmTitle(repeater.name)),
          content: Text(l10n.rotaConfirmBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              key: const ValueKey('rota-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.rotaConfirmGo),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() {
      _sending = true;
      _start = null;
    });
    final start = await startRepeaterOta(line);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _start = start;
    });
    if (start.outcome == OtaStartOutcome.started ||
        start.outcome == OtaStartOutcome.noReply) {
      _startScan();
    }
  }

  void _startScan() {
    _scan?.cancel();
    setState(() {
      _found.clear();
      _scanning = true;
      _scanned = true;
      _scanError = null;
    });
    _scan = ref
        .read(repeaterOtaScanProvider)()
        .listen(
          (device) {
            if (mounted) setState(() => _found[device.deviceId] = device);
          },
          onError: (Object error) {
            if (mounted) {
              setState(() {
                _scanError = '$error';
                _scanning = false;
              });
            }
          },
          onDone: () {
            if (mounted) setState(() => _scanning = false);
          },
        );
  }

  void _flash(BleTarget device) {
    _scan?.cancel();
    setState(() => _scanning = false);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OtaUpdateScreen(
          deviceId: device.deviceId,
          deviceName: device.label,
          firmwareVersionCode: 0,
          forRepeater: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final radioKey = ref.watch(radioKeyProvider);
    final contacts = radioKey == null
        ? const <Contact>[]
        : ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[];
    final repeaters = [
      for (final c in contacts)
        if (NodeType.fromByte(c.type) == NodeType.repeater) c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final repeater = repeaters.where((c) => c.publicKey == _picked).firstOrNull;
    // Watched so the line, and its ear for replies, lives as long as
    // this page does.
    if (repeater != null) {
      ref.watch(repeaterCommandLineProvider(repeater.publicKey));
    }
    final role = repeater == null
        ? null
        : ref.watch(serverRolesProvider)[repeater.publicKey];
    final admin = role == ServerRole.admin;
    final canFlash =
        ref.watch(repeaterOtaCanFlashProvider) ?? canUpdateFirmwareOverBle;
    final start = _start;
    final devices = [
      for (final d in _found.values)
        if (_showAll || looksLikeUpdateMode(d.label)) d,
    ]..sort((a, b) => (b.rssi ?? -999).compareTo(a.rssi ?? -999));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.rotaTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _StepTitle(number: 1, text: l10n.rotaStepPick),
          if (radioKey == null)
            Text(l10n.connectToTheRadioFirst)
          else if (repeaters.isEmpty)
            Text(l10n.rotaNoRepeaters)
          else ...[
            DropdownButtonFormField<String>(
              key: const ValueKey('rota-repeater'),
              initialValue: repeater?.publicKey,
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.rotaRepeater),
              items: [
                for (final c in repeaters)
                  DropdownMenuItem(value: c.publicKey, child: Text(c.name)),
              ],
              onChanged: _sending
                  ? null
                  : (key) => setState(() {
                      _picked = key;
                      _loginNote = null;
                      _start = null;
                    }),
            ),
            if (repeater != null && admin)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  l10n.rotaLoggedIn,
                  key: const ValueKey('rota-logged-in'),
                ),
              ),
            if (repeater != null && !admin) ...[
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('rota-password'),
                controller: _password,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: l10n.rotaAdminPassword),
                onSubmitted: (_) => _login(repeater),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonal(
                  key: const ValueKey('rota-login'),
                  onPressed: _loggingIn ? null : () => _login(repeater),
                  child: Text(l10n.logIn),
                ),
              ),
            ],
            if (_loginNote case final note?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(liveRegion: true, child: Text(note)),
              ),
          ],
          const SizedBox(height: 16),
          _StepTitle(number: 2, text: l10n.rotaStepKnow),
          for (final point in [
            l10n.rotaPointLeaves,
            l10n.rotaPointRange,
            l10n.rotaPointBoards,
            l10n.rotaPointCable,
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('• '),
                  Expanded(child: Text(point)),
                ],
              ),
            ),
          const SizedBox(height: 16),
          _StepTitle(number: 3, text: l10n.rotaStepStart),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              key: const ValueKey('rota-start'),
              icon: const Icon(Icons.system_update_alt),
              label: Text(l10n.rotaStartButton),
              onPressed: repeater != null && admin && !_sending
                  ? () => _sendStart(repeater)
                  : null,
            ),
          ),
          if (repeater == null || !admin)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                l10n.rotaLoginFirst,
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (_sending) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
            const SizedBox(height: 4),
            Text(l10n.rotaSending),
          ],
          if (start != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(switch (start.outcome) {
                  OtaStartOutcome.started => l10n.rotaStarted(start.reply),
                  OtaStartOutcome.refused => l10n.rotaRefused(start.reply),
                  OtaStartOutcome.noReply => l10n.rotaNoReply,
                  OtaStartOutcome.notSent => l10n.theRadioCouldNotSendIt,
                }, key: const ValueKey('rota-start-result')),
              ),
            ),
          const SizedBox(height: 16),
          _StepTitle(number: 4, text: l10n.rotaStepFind),
          if (!canFlash)
            Text(l10n.rotaCantFlashHere, key: const ValueKey('rota-cant-flash'))
          else ...[
            Text(l10n.rotaFindHint),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('rota-scan'),
                  icon: const Icon(Icons.bluetooth_searching),
                  label: Text(_scanned ? l10n.scanAgain : l10n.rotaScan),
                  onPressed: _scanning ? null : _startScan,
                ),
                if (_scanning)
                  const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            SwitchListTile(
              key: const ValueKey('rota-show-all'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.showAllBluetoothDevices),
              value: _showAll,
              onChanged: (on) => setState(() => _showAll = on),
            ),
            if (_scanError case final error?) Text(error),
            for (final d in devices)
              ListTile(
                key: ValueKey('rota-device-${d.deviceId}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.memory),
                title: Text(d.label.isEmpty ? d.deviceId : d.label),
                subtitle: d.rssi == null ? null : Text('${d.rssi} dBm'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _flash(d),
              ),
            if (_scanned && !_scanning && devices.isEmpty)
              Text(l10n.rotaNothingFound, key: const ValueKey('rota-none')),
          ],
          const SizedBox(height: 16),
          _StepTitle(number: 5, text: l10n.rotaStepTrouble),
          Text(l10n.rotaFailAdvice),
        ],
      ),
    );
  }
}

class _StepTitle extends StatelessWidget {
  const _StepTitle({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        '$number. $text',
        style: Theme.of(context).textTheme.titleMedium,
      ),
    ),
  );
}
