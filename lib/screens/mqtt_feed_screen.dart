import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/cover_mode.dart';
import '../app/mqtt_bridge.dart';
import '../app/mqtt_packets.dart' show MqttHeard;
import '../l10n/l10n.dart';
import 'pin_pad.dart';

/// The last packets others shared through a server.
class MqttFeedScreen extends ConsumerWidget {
  const MqttFeedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final feed = ref.watch(mqttFeedProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mqFeed)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.mqFeedNote),
          ),
          Expanded(
            child: feed.isEmpty
                ? Center(child: Text(l10n.mqFeedEmpty))
                : ListView.builder(
                    itemCount: feed.length,
                    itemBuilder: (context, i) => _HeardTile(heard: feed[i]),
                  ),
          ),
        ],
      ),
    );
  }
}

class _HeardTile extends StatelessWidget {
  const _HeardTile({required this.heard});

  final MqttHeard heard;

  @override
  Widget build(BuildContext context) {
    final time = MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(heard.at));
    final by = heard.observerName.isNotEmpty
        ? heard.observerName
        : heard.observer.length > 8
        ? heard.observer.substring(0, 8)
        : heard.observer;
    final signal = [
      if (heard.region.isNotEmpty) heard.region,
      if (heard.snr case final snr?) 'SNR ${snr.toStringAsFixed(1)} dB',
      if (heard.rssi case final rssi?) 'RSSI $rssi dBm',
    ].join(' · ');
    return ListTile(
      title: Text('${heard.packet.kind.name} · ${heard.route.name}'),
      subtitle: Text(
        [
          if (by.isNotEmpty) context.l10n.mqHeardBy(by),
          if (signal.isNotEmpty) signal,
          heard.hash,
        ].join('\n'),
      ),
      trailing: Text(time),
    );
  }
}
