import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/mqtt_backlog.dart' show mqttPerMinute;
import '../app/mqtt_bridge.dart';
import '../app/mqtt_packets.dart' show mqttListenTopic, mqttPacketTopic;
import '../l10n/l10n.dart';
import '../widgets/core_widgets.dart';
import '../widgets/notice.dart';
import 'mqtt_feed_screen.dart';
import 'mqtt_server_screen.dart';
import 'pin_pad.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// How a problem with a server is put to the person.
String mqttProblemText(AppLocalizations l10n, MqttProblem problem) =>
    switch (problem) {
      MqttProblem.unreachable => l10n.mqBadReach,
      MqttProblem.signIn => l10n.mqBadSignIn,
      MqttProblem.certificate => l10n.mqBadTls,
      MqttProblem.clearText => l10n.mqBadClear,
      MqttProblem.signing => l10n.mqBadSigning,
      MqttProblem.secureStorage => l10n.mqBadSecure,
      MqttProblem.settings => l10n.mqBadSettings,
    };

/// A way to sign in, in words.
String mqttSignInText(AppLocalizations l10n, MqttSignIn kind) => switch (kind) {
  MqttSignIn.none => l10n.mqSignNone,
  MqttSignIn.password => l10n.mqSignPassword,
  MqttSignIn.token => l10n.mqSignToken,
};

/// The MQTT servers: what they are doing, and what leaves the phone.
class MqttScreen extends ConsumerWidget {
  const MqttScreen({super.key});

  Future<void> _open(BuildContext context, MqttServer? server) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MqttServerScreen(server: server),
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(coverModeProvider)) return const CoverGate();
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final servers = ref.watch(mqttServersProvider).value;
    final full = (servers?.length ?? 0) >= mqttMaxServers;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mqttBridge)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(padding: const EdgeInsets.all(16), child: Text(l10n.mqIntro)),
          for (final s in servers ?? const <MqttServer>[])
            _ServerCard(
              key: ValueKey('mqtt-${s.id}'),
              server: s,
              onEdit: () => _open(context, s),
            ),
          if (servers != null && servers.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l10n.mqNone, textAlign: TextAlign.center),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton.icon(
              key: const ValueKey('mqtt-add'),
              icon: const Icon(Icons.add),
              label: Text(full ? l10n.mqFull(mqttMaxServers) : l10n.mqAdd),
              onPressed: full || servers == null
                  ? null
                  : () => _open(context, null),
            ),
          ),
          ListTile(
            key: const ValueKey('mqtt-feed'),
            leading: const Icon(Icons.cloud_download_outlined),
            title: Text(l10n.mqFeed),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const MqttFeedScreen()),
            ),
          ),
          SectionLabel(l10n.mqLeavesTitle),
          for (final text in [
            l10n.mqLeavesBasics,
            l10n.mqLeavesAlso,
            l10n.mqLeavesName,
            l10n.mqLeavesPlace,
            l10n.mqLeavesPublic,
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(text),
            ),
        ],
      ),
    );
  }
}

class _ServerCard extends ConsumerWidget {
  const _ServerCard({required this.server, required this.onEdit, super.key});

  final MqttServer server;
  final VoidCallback onEdit;

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.mqRemoveTitle(_name(l10n))),
        content: Text(l10n.mqRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (sure ?? false) {
      await ref.read(mqttServerEditorProvider).remove(server.id);
    }
  }

  String _name(AppLocalizations l10n) => switch (server) {
    MqttServer(:final name) when name.isNotEmpty => name,
    MqttServer(:final host) when host.isNotEmpty => host,
    _ => l10n.mqttHost,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final status =
        ref.watch(mqttStatusProvider.select((all) => all[server.id])) ??
        const MqttStatus();
    final observer = switch (status.observer) {
      '' when server.separateKey => '…',
      '' => ref.watch(radioKeyProvider) ?? '…',
      final key => key,
    };
    final phase = switch (status.phase) {
      MqttPhase.off => l10n.mqOff,
      MqttPhase.waitingForRadio => l10n.mqWaitRadio,
      MqttPhase.waitingForWifi => l10n.mqWaitWifi,
      MqttPhase.connecting => l10n.widgetConnecting,
      MqttPhase.connected => l10n.widgetConnected,
      MqttPhase.retrying => l10n.mqRetrying(status.attempt),
      MqttPhase.failed => l10n.mqFailed,
    };
    final running = server.enabled;
    final lines = [
      '${server.host}:${server.port}',
      l10n.mqSignInLine(mqttSignInText(l10n, server.signIn)),
      if (server.share) l10n.mqTopicLine(mqttPacketTopic(server, observer)),
      if (server.listens) l10n.mqListenLine(mqttListenTopic(server)),
      if (running && server.share) ...[
        '${l10n.mqSent(status.sent)} · ${l10n.mqWaiting(status.waiting)}',
        if (status.leftOut > 0) l10n.mqLeftOut(status.leftOut),
        if (status.limited) l10n.mqLimited(mqttPerMinute),
      ],
      if (running && server.listens)
        l10n.mqIncoming(status.fresh, status.repeats, status.refused),
    ];
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: ValueKey('mqtt-on-${server.id}'),
              title: Text(_name(l10n)),
              subtitle: Text(phase),
              value: server.enabled,
              onChanged: (on) {
                // Settings that can't work are shown where they can be put
                // right.
                if (on && mqttFaults(server).isNotEmpty) {
                  showNotice(context, l10n.mqBadSettings);
                  onEdit();
                  return;
                }
                ref
                    .read(mqttServerEditorProvider)
                    .setEnabled(server.id, on: on);
              },
            ),
            if (status.phase == MqttPhase.retrying &&
                ref.watch(mqttOfflineProvider))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(l10n.msndNoInternet),
              )
            else if (status.problem case final problem?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  mqttProblemText(l10n, problem),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(lines.join('\n'), style: theme.textTheme.bodySmall),
            ),
            if (server.carriedOver)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  [
                    l10n.mqCarried,
                    if (!server.tls) l10n.mqCarriedClear,
                  ].join(' '),
                ),
              ),
            SwitchListTile(
              key: ValueKey('mqtt-wifi-${server.id}'),
              title: Text(l10n.mqWifiOnly),
              value: server.wifiOnly,
              onChanged: (on) => ref
                  .read(mqttServerEditorProvider)
                  .setWifiOnly(server.id, on: on),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Wrap(
                spacing: 8,
                children: [
                  if (status.phase == MqttPhase.retrying ||
                      status.phase == MqttPhase.failed ||
                      status.phase == MqttPhase.waitingForWifi)
                    TextButton(
                      onPressed: () =>
                          ref.read(mqttBridgeProvider).tryNow(server.id),
                      child: Text(l10n.tryNow),
                    ),
                  TextButton(
                    key: ValueKey('mqtt-edit-${server.id}'),
                    onPressed: onEdit,
                    child: Text(l10n.mqEdit),
                  ),
                  TextButton(
                    key: ValueKey('mqtt-remove-${server.id}'),
                    onPressed: () => _remove(context, ref),
                    child: Text(l10n.remove),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
