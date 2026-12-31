import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart' show NodeType;
import 'antenna_hunt_screen.dart';

/// Picks the repeater to hunt with the antenna.
class CoverageHuntScreen extends ConsumerWidget {
  const CoverageHuntScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final connected = ref.watch(connectionProvider) is Connected;
    final repeaters = [
      for (final c
          in ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
        if (c.type == NodeType.repeater.value) c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.antennaHunt)),
      body: ListView.builder(
        itemCount: repeaters.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Text(l10n.covHuntIntro),
                  if (!connected) Text(l10n.connectARadioToUseThis),
                  if (repeaters.isEmpty) Text(l10n.covHuntEmpty),
                ],
              ),
            );
          }
          final r = repeaters[i - 1];
          return ListTile(
            leading: const Icon(Icons.cell_tower),
            title: Text(r.name),
            trailing: const Icon(Icons.chevron_right),
            enabled: connected,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    AntennaHuntScreen(publicKey: r.publicKey, name: r.name),
              ),
            ),
          );
        },
      ),
    );
  }
}
