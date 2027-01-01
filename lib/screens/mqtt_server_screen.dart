import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/cover_mode.dart';
import '../app/mqtt_bridge.dart';
import '../l10n/l10n.dart';
import '../widgets/core_widgets.dart';
import '../widgets/notice.dart';
import 'mqtt_screen.dart' show mqttSignInText;
import 'pin_pad.dart';
import '../widgets/light_tap.dart';

/// The settings of one MQTT server, or of a new one.
class MqttServerScreen extends ConsumerStatefulWidget {
  const MqttServerScreen({super.key, this.server});

  final MqttServer? server;

  @override
  ConsumerState<MqttServerScreen> createState() => _MqttServerScreenState();
}

class _MqttServerScreenState extends ConsumerState<MqttServerScreen> {
  late final MqttServer _first =
      widget.server ??
      MqttServer(
        id: MqttServerEditor.newId(
          ref.read(mqttServersProvider).value ?? const [],
        ),
      );
  late final _name = TextEditingController(text: _first.name);
  late final _host = TextEditingController(text: _first.host);
  late final _port = TextEditingController(text: '${_first.port}');
  late final _path = TextEditingController(text: _first.path);
  late final _prefix = TextEditingController(text: _first.prefix);
  late final _region = TextEditingController(text: _first.region);
  late final _topic = TextEditingController(text: _first.ownTopic);
  late final _user = TextEditingController(text: _first.username);
  final _password = TextEditingController();

  late bool _tls = _first.tls;
  late bool _clearTextOk = _first.clearTextOk;
  late bool _webSocket = _first.webSocket;
  late bool _earlier = _first.ownTopic != null;
  late bool _share = _first.share;
  late bool _direct = _first.shareDirect;
  late bool _own = _first.shareOwn;
  late bool _listen = _first.listen;
  late bool _wifiOnly = _first.wifiOnly;
  late bool _separateKey = _first.separateKey;
  late MqttSignIn _signIn = _first.signIn;
  bool _local = false;

  /// What the password kept for this server is for.
  MqttTarget? _keptFor;
  bool _saving = false;

  /// What to put right, once saving was tried.
  Set<MqttFault> _faults = const {};

  @override
  void initState() {
    super.initState();
    ref.read(mqttServerEditorProvider).passwordTarget(_first.id).then((kept) {
      if (mounted) setState(() => _keptFor = kept);
    });
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _host,
      _port,
      _path,
      _prefix,
      _region,
      _topic,
      _user,
      _password,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The settings as they are on the page.
  MqttServer get _entered {
    final host = _host.text.trim();
    return MqttServer(
      id: _first.id,
      name: _name.text.trim().isEmpty ? host : _name.text.trim(),
      enabled: _first.enabled,
      host: host,
      port: int.tryParse(_port.text.trim()) ?? 0,
      tls: _tls,
      clearTextOk: !_tls && _clearTextOk,
      webSocket: _webSocket,
      path: _path.text.trim().isEmpty ? '/mqtt' : _path.text.trim(),
      ownTopic: _earlier ? _topic.text.trim() : null,
      prefix: _prefix.text.trim(),
      region: _region.text.trim().toUpperCase(),
      share: _share,
      shareDirect: _share && _direct,
      shareOwn: _share && _own,
      listen: _listen && _canListen,
      wifiOnly: _wifiOnly,
      signIn: _signIn,
      username: _signIn == MqttSignIn.password ? _user.text.trim() : '',
      separateKey: _separateKey,
      clientId: _first.clientId,
    );
  }

  bool get _canListen => _mayListen && !_webSocket;
  bool get _mayListen => _first.id == mqttMainId && !_earlier;

  void _preset({required bool local}) => setState(() {
    _local = local;
    _tls = !local;
    _port.text = local ? '1883' : '8883';
    _clearTextOk = false;
  });

  Future<void> _save() async {
    final l10n = context.l10n;
    final next = _entered;
    final faults = mqttFaults(next);
    setState(() => _faults = faults);
    if (faults.isNotEmpty) return showNotice(context, l10n.mqBadSettings);
    setState(() => _saving = true);
    final kept = await ref
        .read(mqttServerEditorProvider)
        .save(
          next,
          password: _signIn != MqttSignIn.password
              ? ''
              : _password.text.isEmpty
              ? null
              : _password.text,
        );
    if (!mounted) return;
    showNotice(context, kept ? l10n.mqttSaved : l10n.mqttPasswordNotSaved);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    String? fault(MqttFault which, String text) =>
        _faults.contains(which) ? text : null;
    final clearFault = switch (_faults) {
      final f when f.contains(MqttFault.clearText) => l10n.mqBadClear,
      final f when f.contains(MqttFault.clearTextNotAgreed) =>
        l10n.mqFaultAgree,
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.server == null ? l10n.mqAdd : l10n.mqEdit),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (widget.server == null) ...[
            SectionLabel(l10n.mqPreset),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final local in [false, true])
                    ChoiceChip(
                      key: ValueKey(local ? 'mqtt-local' : 'mqtt-custom'),
                      label: Text(
                        local ? l10n.mqPresetLocal : l10n.mqPresetCustom,
                      ),
                      selected: _local == local,
                      onSelected: ticked((_) => _preset(local: local)),
                    ),
                ],
              ),
            ),
          ],
          _Field(_name, l10n.mqName, most: 40),
          _Field(
            _host,
            l10n.mqttHost,
            type: TextInputType.url,
            error: fault(MqttFault.host, l10n.mqFaultHost),
          ),
          _Field(
            _port,
            l10n.mqttPort,
            type: TextInputType.number,
            error: fault(MqttFault.port, l10n.mqFaultPort),
          ),
          SwitchListTile(
            key: const ValueKey('mqtt-tls'),
            title: Text(l10n.mqttTls),
            value: _tls,
            onChanged: (v) => setState(() => _tls = v),
          ),
          if (!_tls)
            CheckboxListTile(
              key: const ValueKey('mqtt-clear'),
              title: Text(l10n.mqClearAgree),
              subtitle: Text(
                clearFault ?? l10n.mqClearNote,
                style: clearFault == null
                    ? null
                    : TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              value: _clearTextOk,
              onChanged: (v) => setState(() => _clearTextOk = v ?? false),
            ),
          SwitchListTile(
            title: Text(l10n.mqWebSocket),
            value: _webSocket,
            onChanged: (v) => setState(() => _webSocket = v),
          ),
          if (_webSocket)
            _Field(
              _path,
              l10n.mqPath,
              error: fault(MqttFault.path, l10n.mqFaultPath),
            ),
          SwitchListTile(
            title: Text(l10n.mqWifiOnly),
            value: _wifiOnly,
            onChanged: (v) => setState(() => _wifiOnly = v),
          ),
          SectionLabel(l10n.mqSignIn),
          RadioGroup<MqttSignIn>(
            groupValue: _signIn,
            onChanged: (v) => setState(() => _signIn = v ?? _signIn),
            child: Column(
              children: [
                for (final kind in MqttSignIn.values)
                  RadioListTile<MqttSignIn>(
                    key: ValueKey('mqtt-sign-${kind.name}'),
                    value: kind,
                    title: Text(mqttSignInText(l10n, kind)),
                    subtitle: kind == MqttSignIn.token
                        ? Text(l10n.mqSignTokenNote)
                        : null,
                  ),
              ],
            ),
          ),
          if (_signIn == MqttSignIn.password) ...[
            _Field(
              _user,
              l10n.mqttUsername,
              error: fault(MqttFault.username, l10n.mqFaultUser),
            ),
            // A kept password is only for the address and name it was
            // entered with.
            ListenableBuilder(
              listenable: Listenable.merge([_host, _port, _user]),
              builder: (_, _) => _Field(
                _password,
                l10n.mqttPassword,
                secret: true,
                help: _keptFor == mqttTarget(_entered)
                    ? l10n.mqPasswordKept
                    : null,
              ),
            ),
          ],
          SwitchListTile(
            key: const ValueKey('mqtt-key'),
            title: Text(l10n.mqSeparateKey),
            subtitle: Text(l10n.mqSeparateKeyNote),
            value: _separateKey,
            onChanged: (v) => setState(() => _separateKey = v),
          ),
          SectionLabel(l10n.mqLeavesTitle),
          SwitchListTile(
            key: const ValueKey('mqtt-share'),
            title: Text(l10n.mqShare),
            subtitle: Text(l10n.mqShareNote),
            value: _share,
            onChanged: (v) => setState(() => _share = v),
          ),
          SwitchListTile(
            key: const ValueKey('mqtt-direct'),
            title: Text(l10n.mqShareDirect),
            subtitle: Text(l10n.mqShareDirectNote),
            value: _share && _direct,
            onChanged: _share ? (v) => setState(() => _direct = v) : null,
          ),
          SwitchListTile(
            key: const ValueKey('mqtt-own'),
            title: Text(l10n.mqShareOwn),
            subtitle: Text(l10n.mqShareOwnNote),
            value: _share && _own,
            onChanged: _share ? (v) => setState(() => _own = v) : null,
          ),
          if (_first.ownTopic != null)
            SwitchListTile(
              key: const ValueKey('mqtt-earlier'),
              title: Text(l10n.mqEarlier),
              value: _earlier,
              onChanged: (v) => setState(() => _earlier = v),
            ),
          const SizedBox(height: 12),
          if (_earlier)
            _Field(
              _topic,
              l10n.mqttTopic,
              help: l10n.mqttTopicHelp('{radio}'),
              error: fault(MqttFault.topic, l10n.mqFaultTopic),
            )
          else ...[
            _Field(
              _region,
              l10n.mqRegion,
              help: l10n.mqRegionHelp,
              most: 8,
              error: fault(MqttFault.region, l10n.mqRegionHelp),
            ),
            _Field(
              _prefix,
              l10n.mqPrefix,
              error: fault(MqttFault.prefix, l10n.mqFaultPrefix),
            ),
          ],
          if (_mayListen)
            SwitchListTile(
              key: const ValueKey('mqtt-listen'),
              title: Text(l10n.mqListen),
              subtitle: Text(
                _canListen ? l10n.mqListenNote : l10n.mqListenWebSocket,
              ),
              value: _listen && _canListen,
              onChanged: _canListen ? (v) => setState(() => _listen = v) : null,
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton(
              key: const ValueKey('mqtt-save'),
              onPressed: _saving ? null : _save,
              child: Text(l10n.save),
            ),
          ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field(
    this.controller,
    this.label, {
    this.secret = false,
    this.help,
    this.error,
    this.type,
    this.most,
  });

  final TextEditingController controller;
  final String label;
  final bool secret;
  final String? help;
  final String? error;
  final TextInputType? type;
  final int? most;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: TextField(
      controller: controller,
      obscureText: secret,
      autocorrect: false,
      enableSuggestions: !secret,
      keyboardType: type,
      maxLength: most,
      decoration: InputDecoration(
        labelText: label,
        helperText: help,
        helperMaxLines: 4,
        errorText: error,
        errorMaxLines: 4,
        counterText: '',
      ),
    ),
  );
}
