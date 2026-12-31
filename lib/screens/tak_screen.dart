import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/tak_feed.dart';
import '../l10n/l10n.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// Sets up sharing with TAK: sending the mesh's positions out, and showing
/// the positions TAK users send on the map.
class TakScreen extends ConsumerStatefulWidget {
  const TakScreen({super.key});

  @override
  ConsumerState<TakScreen> createState() => _TakScreenState();
}

class _TakScreenState extends ConsumerState<TakScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController();
  final _listenPort = TextEditingController();
  bool _loaded = false;

  @override
  void dispose() {
    for (final c in [_host, _port, _listenPort]) {
      c.dispose();
    }
    super.dispose();
  }

  void _load(TakConfig c) {
    _loaded = true;
    _host.text = c.host;
    _port.text = '${c.port}';
    _listenPort.text = '${c.listenPort}';
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save(TakConfig next) =>
      ref.read(takSettingsProvider.notifier).save(next);

  Future<void> _setSending(TakConfig config, bool on) async {
    if (!on) return _save(config.copyWith(enabled: false));
    final l10n = context.l10n;
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim());
    if (host.isEmpty) return _say(l10n.takBadHost);
    if (port == null || !takPortOk(port)) return _say(l10n.takBadPort);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.takConsentTitle),
        content: SingleChildScrollView(
          child: Text(l10n.takConsentBody('$host:$port')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('tak-agree'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.takTurnOn),
          ),
        ],
      ),
    );
    if (agreed != true || !mounted) return;
    await _save(config.copyWith(enabled: true, host: host, port: port));
  }

  Future<void> _setShowing(TakConfig config, bool on) async {
    if (!on) return _save(config.copyWith(showOnMap: false));
    final port = int.tryParse(_listenPort.text.trim());
    if (port == null || !takPortOk(port)) return _say(context.l10n.takBadPort);
    await _save(config.copyWith(showOnMap: true, listenPort: port));
  }

  String _sendStatus(
    AppLocalizations l10n,
    TakConfig config,
    TakSendStatus status, {
    required bool connected,
  }) {
    if (!config.enabled) return l10n.takStatusOff;
    if (!connected) return l10n.takStatusNoRadio;
    if (status.error case final error?) return l10n.takStatusError(error);
    final sent = status.sent;
    final at = status.at;
    if (sent == null || at == null) return l10n.takStatusWaiting;
    return l10n.takStatusSent(
      sent,
      TimeOfDay.fromDateTime(at.toLocal()).format(context),
    );
  }

  String _listenStatus(
    AppLocalizations l10n,
    TakConfig config,
    TakHeard heard,
  ) {
    if (!config.showOnMap) return l10n.takStatusOff;
    if (heard.error case final error?) return l10n.takListenError(error);
    final listening = l10n.takListenStatus(
      config.listenPort,
      // Under the cover, how many people were heard stays out of sight.
      ref.watch(coverModeProvider) ? 0 : heard.contacts.length,
    );
    return heard.groupFailed
        ? '$listening\n${l10n.takGroupFailed(takGroup)}'
        : listening;
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final config = ref.watch(takSettingsProvider).value;
    final l10n = context.l10n;
    if (config == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.takShare)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!_loaded) _load(config);
    // Keeps both halves running while this page is open, as the app does.
    ref.watch(takRunnerProvider);
    final status = ref.watch(takSendStatusProvider);
    final heard = ref.watch(takHeardProvider);
    final connected = ref.watch(connectionProvider) is Connected;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.takShare)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.takIntro),
          ),
          SwitchListTile(
            key: const Key('tak-send'),
            title: Text(l10n.takShare),
            subtitle: Text(
              _sendStatus(l10n, config, status, connected: connected),
            ),
            value: config.enabled,
            onChanged: (on) => _setSending(config, on),
          ),
          _TakField(
            fieldKey: const Key('tak-host'),
            controller: _host,
            label: l10n.takHost,
            locked: config.enabled,
            type: TextInputType.url,
          ),
          _TakField(
            fieldKey: const Key('tak-port'),
            controller: _port,
            label: l10n.takPort,
            locked: config.enabled,
            type: TextInputType.number,
            formatters: digits,
          ),
          const Divider(),
          SwitchListTile(
            key: const Key('tak-show'),
            title: Text(l10n.takShowOnMap),
            subtitle: Text(_listenStatus(l10n, config, heard)),
            value: config.showOnMap,
            onChanged: (on) => _setShowing(config, on),
          ),
          _TakField(
            fieldKey: const Key('tak-listen-port'),
            controller: _listenPort,
            label: l10n.takListenPort,
            locked: config.showOnMap,
            type: TextInputType.number,
            formatters: digits,
          ),
          SwitchListTile(
            key: const Key('tak-group'),
            title: Text(l10n.takJoinGroup(takGroup)),
            value: config.joinGroup,
            onChanged: config.showOnMap
                ? null
                : (on) => _save(config.copyWith(joinGroup: on)),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              l10n.takIncomingNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// One text field on the page. While [locked] it can't be changed and says
/// how to change it.
class _TakField extends StatelessWidget {
  const _TakField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.locked,
    this.type,
    this.formatters,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final bool locked;
  final TextInputType? type;
  final List<TextInputFormatter>? formatters;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: TextField(
      key: fieldKey,
      controller: controller,
      enabled: !locked,
      keyboardType: type,
      inputFormatters: formatters,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: label,
        helperText: locked ? context.l10n.takLockedHint : null,
        helperMaxLines: 3,
      ),
    ),
  );
}
