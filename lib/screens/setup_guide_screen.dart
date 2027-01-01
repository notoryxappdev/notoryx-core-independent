import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/demo_mode.dart';
import '../app/demo.dart' show demoProvider;
import '../app/getting_started.dart';
import '../l10n/l10n.dart';
import 'connect_screen.dart';
import 'connection_log_screen.dart';
import 'demo_gate.dart';

/// Helps with a first radio: picks a way to connect, says what to check
/// when that doesn't work, and leads on to the Get started list. It only
/// explains. Nothing on the radio is changed from here.
class SetupGuideScreen extends ConsumerWidget {
  const SetupGuideScreen({super.key});

  void _connect(BuildContext context, {bool wifi = false}) => unawaited(
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ConnectScreen(wifi: wifi))),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state = ref.watch(connectionProvider);
    final usb = ref.watch(radioConnectorProvider).supportsUsb;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.setupTitle),
        actions: const [ConnectionLogButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          if (state case Connected(:final radio))
            _ConnectedCard(name: radio.self.name),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.setupIntro),
          ),
          _Heading(l10n.setupHow),
          _Way(
            key: const ValueKey('setup-bluetooth'),
            icon: Icons.bluetooth,
            title: l10n.bluetoothHeader,
            detail: l10n.setupBluetooth,
            // A browser has no Bluetooth for this.
            onTap: kIsWeb ? null : () => _connect(context),
          ),
          _Way(
            key: const ValueKey('setup-usb'),
            icon: Icons.usb,
            title: l10n.usbHeader,
            detail: l10n.setupUsb,
            onTap: usb ? () => _connect(context) : null,
          ),
          _Way(
            key: const ValueKey('setup-wifi'),
            icon: Icons.wifi,
            title: l10n.wifiHeader,
            detail: l10n.setupWifi,
            onTap: kIsWeb ? null : () => _connect(context, wifi: true),
          ),
          if (ref.watch(demoOfferedProvider))
            _Way(
              key: const ValueKey('setup-demo'),
              icon: Icons.science_outlined,
              title: l10n.demoTry,
              detail: l10n.demoAbout,
              onTap: () => unawaited(ref.read(demoProvider.notifier).start()),
            ),
          _Heading(l10n.setupTips),
          _Tip(Icons.power_settings_new, l10n.setupTipPower),
          _Tip(Icons.phonelink_off, l10n.setupTipOther),
          _Tip(Icons.lock_open, l10n.setupTipPermission),
          _Tip(Icons.cable, l10n.setupTipCable),
          _Tip(Icons.memory, l10n.setupTipFirmware),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('setup-later'),
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(l10n.setupLater),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.setupNoChange, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

/// Says a radio is connected and where to go from here.
class _ConnectedCard extends ConsumerWidget {
  const _ConnectedCard({required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Card(
      key: const ValueKey('setup-connected'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.connectedTo(name),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(l10n.setupNext),
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('setup-show-steps'),
              onPressed: () {
                unawaited(
                  ref.read(gettingStartedProvider.notifier).setHidden(false),
                );
                Navigator.of(context).popUntil((route) => route.isFirst);
              },
              child: Text(l10n.setupShowSteps),
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

/// One way to connect. Without [onTap] this device can't do it, and it says
/// so.
class _Way extends StatelessWidget {
  const _Way({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(onTap == null ? context.l10n.setupNotHere : detail),
    trailing: onTap == null ? null : const Icon(Icons.chevron_right),
    enabled: onTap != null,
    onTap: onTap,
  );
}

class _Tip extends StatelessWidget {
  const _Tip(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) =>
      ListTile(dense: true, leading: Icon(icon), title: Text(text));
}
