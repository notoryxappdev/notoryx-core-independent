import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/radio_connector.dart';
import '../app/wifi_radios.dart';
import '../l10n/l10n.dart';

/// Reaching a radio over Wi-Fi: a search of the local network where the
/// device allows one, and an address typed by hand.
class WifiConnectSection extends ConsumerStatefulWidget {
  const WifiConnectSection({
    required this.enabled,
    required this.onConnect,
    super.key,
  });

  /// Off while a connection is being made.
  final bool enabled;
  final ValueChanged<TcpTarget> onConnect;

  @override
  ConsumerState<WifiConnectSection> createState() => _WifiConnectSectionState();
}

class _WifiConnectSectionState extends ConsumerState<WifiConnectSection> {
  final _address = TextEditingController();
  WifiAddressProblem? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_fillIn());
  }

  /// Puts the address last used in the field, unless something is being
  /// typed already.
  Future<void> _fillIn() async {
    final last = await ref.read(lastWifiAddressProvider.future);
    if (mounted && last != null && _address.text.isEmpty) {
      _address.text = last;
    }
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _connect(TcpTarget target) {
    unawaited(
      ref
          .read(storeProvider)
          .saveSetting(wifiAddressSetting, wifiAddressText(target)),
    );
    widget.onConnect(target);
  }

  void _connectTyped() {
    final (:target, :problem) = parseWifiAddress(_address.text);
    setState(() => _problem = problem);
    if (target != null) _connect(target);
  }

  void _pick(WifiRadio radio) {
    _address.text = wifiAddressText(radio.target);
    ref.read(wifiSearchProvider.notifier).stop();
    setState(() => _problem = null);
    _connect(radio.target);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    final supported = ref.watch(wifiSearchSupportedProvider);
    final search = supported
        ? ref.watch(wifiSearchProvider)
        : const WifiSearch();
    final searching = search.phase == WifiSearchPhase.searching;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.wifiHeader,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (supported)
                TextButton(
                  key: const ValueKey('wifi-search'),
                  onPressed: searching
                      ? ref.read(wifiSearchProvider.notifier).stop
                      : ref.read(wifiSearchProvider.notifier).start,
                  child: Text(searching ? l10n.wifiStop : l10n.wifiFind),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.wifiNoProtection, style: small),
        ),
        if (!supported)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l10n.wifiTypeOnly, style: small),
          ),
        for (final radio in search.radios)
          ListTile(
            key: ValueKey('wifi-radio-${radio.id}'),
            leading: const Icon(Icons.wifi),
            title: Text(radio.name),
            subtitle: Text(
              [
                radio.target.label,
                if (radio.firmware case final firmware?) firmware,
              ].join(' · '),
            ),
            enabled: widget.enabled,
            onTap: () => _pick(radio),
          ),
        if (searching)
          ListTile(
            leading: const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            title: Text(l10n.wifiSearching),
          )
        else if (search.phase == WifiSearchPhase.failed)
          ListTile(
            leading: const Icon(Icons.wifi_off),
            title: Text(l10n.wifiSearchFailed),
          )
        else if (search.phase == WifiSearchPhase.done && search.radios.isEmpty)
          ListTile(
            leading: const Icon(Icons.wifi_find),
            title: Text(l10n.wifiNothingFound),
            subtitle: Text(l10n.wifiNothingFoundHelp),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('wifi-address'),
                  controller: _address,
                  enabled: widget.enabled,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: l10n.radioAddress,
                    hintText: l10n.t192168150OrHost,
                    errorMaxLines: 3,
                    errorText: switch (_problem) {
                      null => null,
                      WifiAddressProblem.noHost => l10n.wifiNoHost,
                      WifiAddressProblem.badHost => l10n.wifiBadHost,
                      WifiAddressProblem.badPort => l10n.wifiBadPort,
                    },
                  ),
                  onSubmitted: (_) => _connectTyped(),
                ),
              ),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton(
                  key: const ValueKey('wifi-connect'),
                  onPressed: widget.enabled ? _connectTyped : null,
                  child: Text(l10n.connect),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
