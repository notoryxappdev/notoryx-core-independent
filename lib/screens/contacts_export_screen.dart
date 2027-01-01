import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/contacts_export.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';

/// Saves the radio's contacts to a file for a map or a spreadsheet.
class ContactsExportScreen extends ConsumerStatefulWidget {
  const ContactsExportScreen({super.key});

  @override
  ConsumerState<ContactsExportScreen> createState() =>
      _ContactsExportScreenState();
}

class _ContactsExportScreenState extends ConsumerState<ContactsExportScreen> {
  ExportWho _who = ExportWho.all;
  ExportFormat _format = ExportFormat.gpx;
  bool _cards = false;
  bool _busy = false;

  Future<void> _save(List<Contact> contacts, [ShareFrom? share]) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final save = ref.read(contactsFileSaverProvider);
    final connection = ref.read(connectionProvider);
    setState(() => _busy = true);
    String? said;
    try {
      final cards = <String, Uint8List>{};
      if (_cards && connection is Connected) {
        for (final c in contacts) {
          if (!mounted) return;
          try {
            final card = await connection.sync.exportAdvert(
              PublicKey.fromHex(c.publicKey),
            );
            if (card != null) cards[c.publicKey] = card;
          } on RadioDisconnected {
            break; // plain links do for the rest
          } on RadioRequestException {
            // The radio has no card of this one: a plain link does.
          }
        }
      }
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await handOver(
        share,
        save,
        '${_who.fileName}-$day.${_format.name}',
        contactsFile(_format, contacts, cards: cards),
      );
      if (saved ?? false) {
        said = l10n.placesFileSaved;
      }
    } on Object {
      said = l10n.notSaved;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (said != null) messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final connected = ref.watch(connectionProvider) is Connected;
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final all = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final chosen = exportable(all, _who, _format);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.nodeioExportTitle)),
      body: RadioGroup<ExportWho>(
        groupValue: _who,
        onChanged: (v) => setState(() => _who = v ?? _who),
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (final (who, label) in [
              (ExportWho.all, l10n.filterAll),
              (ExportWho.relays, l10n.nodeioRelays),
              (ExportWho.people, l10n.filterPeople),
            ])
              RadioListTile(
                key: ValueKey('nodeio-${who.name}'),
                value: who,
                title: Text(label),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SegmentedButton<ExportFormat>(
                segments: [
                  ButtonSegment(
                    value: ExportFormat.gpx,
                    label: Text(l10n.nodeioGpx),
                  ),
                  ButtonSegment(
                    value: ExportFormat.csv,
                    label: Text(l10n.nodeioCsv),
                  ),
                ],
                selected: {_format},
                onSelectionChanged: (v) => setState(() => _format = v.first),
              ),
            ),
            SwitchListTile(
              key: const ValueKey('nodeio-cards'),
              title: Text(l10n.nodeioCards),
              subtitle: Text(l10n.nodeioCardsDetail),
              value: _cards && connected,
              onChanged: connected ? (on) => setState(() => _cards = on) : null,
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.nodeioCount(chosen.length)),
                  if (_format == ExportFormat.gpx) Text(l10n.nodeioGpxNote),
                  Text(l10n.nodeioPrivacy),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const ValueKey('nodeio-save'),
                    onPressed: chosen.isEmpty || _busy
                        ? null
                        : () => _save(chosen),
                    icon: const Icon(Icons.save_alt),
                    label: Text(l10n.nodeioSave),
                  ),
                  const SizedBox(height: 8),
                  ShareButton(
                    key: const ValueKey('nodeio-share'),
                    onShare: chosen.isEmpty || _busy
                        ? null
                        : (from) => _save(chosen, from),
                  ),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: LinearProgressIndicator(),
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
