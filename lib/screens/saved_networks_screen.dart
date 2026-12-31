import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/network_scan.dart';
import '../app/saved_networks.dart';
import '../l10n/l10n.dart';
import '../presets/area_preset.dart';
import '../presets/area_presets_provider.dart';
import '../radio/radio.dart';
import '../widgets/notice.dart';
import 'wardrive_screen.dart' show askFirst;

/// Asks, then sets the radio to [settings]. Its transmit power stays.
Future<void> joinNetwork(
  BuildContext context,
  WidgetRef ref,
  String name,
  RadioSettings settings,
) async {
  final l10n = context.l10n;
  final yes = await askFirst(
    context,
    title: l10n.netJoinTitle(name),
    body: l10n.netJoinBody(settingsSummary(settings)),
    yes: l10n.join,
  );
  if (!yes || !context.mounted) return;
  String said;
  if (ref.read(networkScanProvider).running) {
    said = l10n.netNotDuringScan;
  } else {
    try {
      await ref
          .read(connectionProvider.notifier)
          .setRadioParams(
            SetRadioParams(
              frequencyMhz: settings.frequencyMhz,
              bandwidthKhz: settings.bandwidthKhz,
              spreadingFactor: settings.spreadingFactor,
              codingRate: settings.codingRate,
            ),
          );
      said = l10n.radioSetToSettings(name);
    } on RadioAway {
      said = l10n.netNotDuringScan;
    } on Object catch (e) {
      said = l10n.couldNotChangeTheRadio(e);
    }
  }
  if (context.mounted) showNotice(context, said);
}

/// The networks the person saved: add, join and remove them.
class SavedNetworksScreen extends ConsumerWidget {
  const SavedNetworksScreen({super.key});

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final entered = await showDialog<SavedNetwork>(
      context: context,
      builder: (_) => _NetworkDialog(settings: ref.read(radioSettingsProvider)),
    );
    if (entered == null) return;
    final result = await saveNetwork(
      ref.read(storeProvider),
      entered.name,
      entered.settings,
    );
    if (!context.mounted) return;
    showNotice(context, switch (result) {
      NetworkSaved.added => l10n.netAdded,
      NetworkSaved.renamed => l10n.netRenamed,
      NetworkSaved.invalid => l10n.netInvalid,
      NetworkSaved.full => l10n.netFull(maxSavedNetworks),
    });
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    SavedNetwork network,
  ) async {
    final yes = await askFirst(
      context,
      title: context.l10n.netRemoveTitle(network.name),
      body: context.l10n.netRemoveBody,
      yes: context.l10n.delete,
    );
    if (yes) await removeNetwork(ref.read(storeProvider), network.settings);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final networks = ref.watch(savedNetworksProvider).value ?? const [];
    final current = ref.watch(radioSettingsProvider);
    final scanning = ref.watch(networkScanProvider.select((s) => s.running));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.netSaved)),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: Text(l10n.netAdd),
        onPressed: () => _add(context, ref),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 88),
        itemCount: networks.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                [
                  l10n.netSavedIntro,
                  if (networks.isEmpty) l10n.netSavedEmpty,
                  if (scanning) l10n.netNotDuringScan,
                ].join('\n\n'),
              ),
            );
          }
          final n = networks[i - 1];
          final inUse = current != null && sameSettings(current, n.settings);
          return ListTile(
            title: Text(n.name),
            subtitle: Text(
              [
                if (inUse) l10n.netInUse,
                settingsSummary(n.settings),
              ].join('\n'),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!inUse)
                  TextButton(
                    onPressed: current == null || scanning
                        ? null
                        : () => joinNetwork(context, ref, n.name, n.settings),
                    child: Text(l10n.join),
                  ),
                IconButton(
                  tooltip: l10n.netRemove,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _remove(context, ref, n),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Asks for a network's name and settings, starting from the radio's own.
class _NetworkDialog extends StatefulWidget {
  const _NetworkDialog({this.settings});

  final RadioSettings? settings;

  @override
  State<_NetworkDialog> createState() => _NetworkDialogState();
}

class _NetworkDialogState extends State<_NetworkDialog> {
  final _name = TextEditingController();
  late final _mhz = TextEditingController(
    text: widget.settings?.frequencyMhz.toStringAsFixed(3) ?? '',
  );
  late final _khz = TextEditingController(
    text: '${widget.settings?.bandwidthKhz ?? ''}',
  );
  late int _sf = widget.settings?.spreadingFactor ?? 7;
  late int _cr = widget.settings?.codingRate ?? 5;
  bool _wrong = false;

  @override
  void dispose() {
    _name.dispose();
    _mhz.dispose();
    _khz.dispose();
    super.dispose();
  }

  double _number(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0;

  void _save() {
    final RadioSettings settings = (
      frequencyMhz: _number(_mhz),
      bandwidthKhz: _number(_khz),
      spreadingFactor: _sf,
      codingRate: _cr,
    );
    if (_name.text.trim().isEmpty || !validSettings(settings)) {
      setState(() => _wrong = true);
      return;
    }
    Navigator.pop(context, SavedNetwork(name: _name.text, settings: settings));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const decimal = TextInputType.numberWithOptions(decimal: true);
    final digits = [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))];
    return AlertDialog(
      title: Text(l10n.netAdd),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            TextField(
              key: const ValueKey('network-name'),
              controller: _name,
              autofocus: true,
              maxLength: maxNetworkName,
              decoration: InputDecoration(labelText: l10n.name),
            ),
            TextField(
              key: const ValueKey('network-mhz'),
              controller: _mhz,
              keyboardType: decimal,
              inputFormatters: digits,
              decoration: InputDecoration(labelText: l10n.rsetFrequency),
            ),
            TextField(
              key: const ValueKey('network-khz'),
              controller: _khz,
              keyboardType: decimal,
              inputFormatters: digits,
              decoration: InputDecoration(labelText: l10n.rsetBandwidth),
            ),
            DropdownButtonFormField<int>(
              initialValue: _sf,
              decoration: InputDecoration(labelText: l10n.rsetSpreading),
              items: [
                for (var sf = 5; sf <= 12; sf++)
                  DropdownMenuItem(value: sf, child: Text('SF$sf')),
              ],
              onChanged: (v) => _sf = v ?? _sf,
            ),
            DropdownButtonFormField<int>(
              initialValue: _cr,
              decoration: InputDecoration(labelText: l10n.rsetCodingRate),
              items: [
                for (var cr = 5; cr <= 8; cr++)
                  DropdownMenuItem(value: cr, child: Text('4/$cr')),
              ],
              onChanged: (v) => _cr = v ?? _cr,
            ),
            if (_wrong)
              Text(
                l10n.netInvalid,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.save)),
      ],
    );
  }
}
