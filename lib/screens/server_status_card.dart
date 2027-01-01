import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/repeater_report.dart' show spanText;
import '../app/status_check.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'server_cards.dart';

/// The last status answer since the page opened, with a button to ask. The
/// battery is at the top of the page.
class ServerStatusCard extends ConsumerWidget {
  const ServerStatusCard({required this.publicKey, super.key});

  final String publicKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final check = ref.watch(statusCheckProvider(publicKey));
    final status = check.status;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CardHeader(
              title: l10n.status,
              busy: check.busy,
              action: l10n.getStatusOrRefresh('${status == null}'),
              onAction: ref.read(statusCheckProvider(publicKey).notifier).check,
            ),
            if (status != null) ...[
              const SizedBox(height: 8),
              _FactGrid(facts: _facts(status, l10n)),
            ],
          ],
        ),
      ),
    );
  }

  static List<_Fact> _facts(ServerStatus s, AppLocalizations l10n) => [
    (Icons.timer_outlined, l10n.statUpFor, spanText(s.upTimeSeconds)),
    (
      Icons.signal_cellular_alt,
      l10n.statLastSignal,
      '${s.lastRssi} dBm · SNR ${s.lastSnr.toStringAsFixed(1)} dB',
    ),
    (Icons.graphic_eq, l10n.noiseFloor, '${s.noiseFloor} dBm'),
    (
      Icons.swap_vert,
      l10n.statPackets,
      l10n.statPacketsValue(s.packetsReceived, s.packetsSent),
    ),
    (
      Icons.hub_outlined,
      l10n.statFlood,
      l10n.statInOut(s.receivedFlood, s.sentFlood),
    ),
    (
      Icons.route_outlined,
      l10n.statDirect,
      l10n.statInOut(s.receivedDirect, s.sentDirect),
    ),
    (
      Icons.copy_all_outlined,
      l10n.statDuplicates,
      '${s.floodDuplicates + s.directDuplicates}',
    ),
    (Icons.cell_tower, l10n.statTransmitting, spanText(s.airTimeSeconds)),
    if (s.receiveAirTimeSeconds case final rx?)
      (Icons.hearing, l10n.statReceiving, spanText(rx)),
    (Icons.queue_outlined, l10n.statSendQueue, '${s.txQueue}'),
    if (s.posts case final posts?)
      (Icons.forum_outlined, l10n.statPosts, '$posts'),
    if (s.receiveErrors case final e?)
      (Icons.error_outline, l10n.statReceiveErrors, '$e'),
  ];
}

typedef _Fact = (IconData icon, String label, String value);

/// Facts side by side, as many as there is room for at the text size.
class _FactGrid extends StatelessWidget {
  const _FactGrid({required this.facts});

  final List<_Fact> facts;

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    final least = MediaQuery.textScalerOf(context).scale(140);
    final small = Theme.of(context).textTheme.bodySmall;
    return LayoutBuilder(
      builder: (context, box) {
        final columns = ((box.maxWidth + _gap) ~/ (least + _gap)).clamp(1, 4);
        final width = (box.maxWidth - _gap * (columns - 1)) / columns;
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (final (icon, label, value) in facts)
              SizedBox(
                // A hair less, so rounding never drops one to the next row.
                width: width - 0.01,
                child: MergeSemantics(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: small),
                            Text(value),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
